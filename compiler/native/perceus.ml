(* Reference counting on [Ir], after Perceus (Reinking, Xie, de Moura and
   Leijen, 2021). Every variable a function binds is owned: it is consumed
   by its last use in an owned position (an argument of a call, a field of a
   new cell, a returned value) and dropped as soon as no later code needs
   it. A use that is not the last one takes a [Dup] first.

   A cell the code drops after reading its fields becomes a reuse token
   when a later allocation on the same path has the same number of fields:
   if the cell is unique at run time its memory is reused in place.

   Inside [Join (x, e, rest)], the variables [rest] needs stay owned by
   [rest]: [e] only borrows them, and a [Return] in [e] (a failed [try])
   drops them on its way out.

   A borrowed parameter ([Borrow]) is lent, never owned: the function
   neither consumes nor drops it, and a known direct call keeps its
   argument for those positions and drops it afterwards if it is dead. A
   field read from a lent variable is lent too, without a reference of its
   own. A lent variable in an owned position takes a [Dup]. *)

open Ir
module IMap = Map.Make (Int)

(* [borrows]: for each function with borrowed parameters, which positions
   are borrowed; [self]: the same for the function being counted;
   [scalars]: its variables that hold C scalars, outside reference
   counting. *)
type state = {
  tokens : (var, unit) Hashtbl.t;
  lent : (var, unit) Hashtbl.t;
  fresh : unit -> var;
  borrows : (string, bool list) Hashtbl.t;
  returns : string -> scalar option;
  self : bool list;
  scalars : Vars.t;
}

let split borrows atoms =
  let pick want =
    atom_vars (List.filteri (fun i _ -> List.nth borrows i = want) atoms)
  in
  (pick false, pick true)

let counted st vars = List.filter (fun v -> not (Vars.mem v st.scalars)) vars

let uses st rhs =
  let owned, borrowed =
    match rhs with
    | Known (name, Direct, args) when Hashtbl.mem st.borrows name ->
        split (Hashtbl.find st.borrows name) args
    | Prim { borrows = true; args; _ } | Unboxed { args; _ } ->
        ([], atom_vars args)
    | Field { path = v, _; _ } | Captured (v, _) | Member (v, _) -> ([], [ v ])
    | rhs -> (rhs_vars rhs, [])
  in
  (counted st owned, counted st borrowed)

let drop st v e =
  if Hashtbl.mem st.tokens v then Free_token (v, e) else Drop (v, e)

(* Gives [token] to the first allocation of [count] fields on each path. *)
let rec assign token count = function
  | Let (x, Alloc ({ token = None; args; _ } as alloc), body)
    when List.length args = count ->
      Some
        (Let
           ( x,
             Alloc { alloc with token = Some { var = token; kept = None } },
             body ))
  | Let (x, rhs, body) ->
      Option.map (fun body -> Let (x, rhs, body)) (assign token count body)
  | If (tests, yes, no) -> (
      match (assign token count yes, assign token count no) with
      | None, None -> None
      | yes', no' ->
          Some
            (If
               ( tests,
                 Option.value yes' ~default:yes,
                 Option.value no' ~default:no )))
  | Join (x, e, rest) -> (
      match assign token count e with
      | Some e -> Some (Join (x, e, rest))
      | None ->
          Option.map (fun rest -> Join (x, e, rest)) (assign token count rest))
  | _ -> None

(* Each use in [occurrences] consumes one reference: the last use of an
   owned variable takes it, the others duplicate. *)
let consume available occurrences =
  let rec go dups available = function
    | [] -> (dups, available)
    | v :: rest ->
        if Vars.mem v available && not (List.mem v rest) then
          go dups (Vars.remove v available) rest
        else go (v :: dups) available rest
  in
  go [] available occurrences

let wrap_dups dups e = List.fold_left (fun e v -> Dup (v, e)) e dups

let rec go st owned borrowed shapes e =
  let live = free e in
  let dead = Vars.elements (Vars.diff owned live) in
  let owned = Vars.inter owned live in
  let e, owned, releases =
    List.fold_left
      (fun (e, owned, releases) v ->
        let reused =
          match IMap.find_opt v shapes with
          | Some count when count > 0 ->
              let token = st.fresh () in
              Option.map (fun e -> (token, count, e)) (assign token count e)
          | _ -> None
        in
        match reused with
        | Some (token, count, e) ->
            Hashtbl.replace st.tokens token ();
            ( e,
              Vars.add token owned,
              (fun body -> Let (token, Reuse (v, { count; fields = [] }), body))
              :: releases )
        | None -> (e, owned, (fun body -> drop st v body) :: releases))
      (e, owned, []) dead
  in
  List.fold_left
    (fun body release -> release body)
    (step st owned borrowed shapes e)
    releases

and step st owned borrowed shapes = function
  | Let (x, Field ({ path = v, _; _ } as field), body)
    when Hashtbl.mem st.lent v ->
      Hashtbl.replace st.lent x ();
      Let
        ( x,
          Field { field with borrowed = true },
          go st owned borrowed shapes body )
  | Let (x, rhs, body) ->
      let after = free body in
      let owned_uses, borrowed_uses = uses st rhs in
      let available =
        Vars.filter
          (fun v -> not (Vars.mem v after || List.mem v borrowed_uses))
          owned
      in
      let dups, left = consume available owned_uses in
      let owned = Vars.diff owned (Vars.diff available left) in
      let shapes =
        match rhs with
        | Field { path = v, _ :: _; count; _ } -> IMap.add v count shapes
        | _ -> shapes
      in
      let owned = if Vars.mem x st.scalars then owned else Vars.add x owned in
      wrap_dups dups (Let (x, rhs, go st owned borrowed shapes body))
  | If (tests, yes, no) ->
      If (tests, go st owned borrowed shapes yes, go st owned borrowed shapes no)
  | Join (x, e, rest) ->
      let needed = Vars.remove x (free rest) in
      let kept = Vars.inter owned needed in
      let e =
        go st (Vars.diff owned needed) (Vars.union borrowed kept) shapes e
      in
      Join (x, e, go st (Vars.add x kept) borrowed shapes rest)
  | Jump (Var v) when not (Vars.mem v owned) -> Dup (v, Jump (Var v))
  | Jump a -> Jump a
  | Return a -> (
      let leaving = Vars.diff borrowed (Vars.of_list (atom_vars [ a ])) in
      let e = Vars.fold (fun v e -> drop st v e) leaving (Return a) in
      match a with Var v when Hashtbl.mem st.lent v -> Dup (v, e) | _ -> e)
  | (Tail _ | Loop _) as call ->
      let occurrences =
        match call with
        | Tail call -> counted st (rhs_vars call)
        | Loop args -> counted st (fst (split st.self args))
        | _ -> []
      in
      let dups, leaving = consume (Vars.union owned borrowed) occurrences in
      wrap_dups dups (Vars.fold (fun v e -> drop st v e) leaving call)
  | Unreachable -> Unreachable
  | (Dup _ | Drop _ | Drop_taken _ | Free_token _) as e -> e

(* Drop specialization: a field [x] read from an owned cell [cell] takes no
   reference at the read. Its [Dup] moves down the code past whatever
   neither consumes [x] nor [cell], and lands before the first code that
   might. If it reaches the drop or the reuse of [cell] first, the cell gives
   [x] its own reference instead ([taken]); if it reaches a drop of [x], the
   two cancel. *)
type pending = { x : var; cell : var; index : int; count : int }

let rec specialize pending e =
  let stop pending e = wrap_dups (List.map (fun p -> p.x) pending) e in
  let split keep = List.partition keep pending in
  let give cell =
    let given, rest = split (fun p -> p.cell = cell) in
    let given, extra =
      List.fold_left
        (fun (given, extra) p ->
          if List.exists (fun q -> q.index = p.index) given then
            (given, p :: extra)
          else (p :: given, extra))
        ([], []) given
    in
    let taken =
      match given with
      | [] -> None
      | p :: _ ->
          let fields = List.sort compare (List.map (fun p -> p.index) given) in
          Some { count = p.count; fields }
    in
    (taken, extra, rest)
  in
  match e with
  | Let (x, Reuse (cell, { fields = []; count }), body) -> (
      match give cell with
      | Some taken, extra, rest ->
          stop extra (Let (x, Reuse (cell, taken), specialize rest body))
      | None, _, _ ->
          Let (x, Reuse (cell, { fields = []; count }), specialize pending body)
      )
  | Let (x, (Field { path = root, indexes; count; borrowed } as read), body) ->
      let blocked, pending = split (fun p -> p.x = root) in
      let read, pending =
        match indexes with
        | [ index ] when not borrowed ->
            ( Field { path = (root, indexes); count; borrowed = true },
              { x; cell = root; index; count } :: pending )
        | _ -> (read, pending)
      in
      stop blocked (Let (x, read, specialize pending body))
  | Let (x, rhs, body) ->
      let used = rhs_vars rhs in
      let blocked, pending =
        split (fun p -> List.mem p.x used || List.mem p.cell used)
      in
      stop blocked (Let (x, rhs, specialize pending body))
  | Drop (v, e) -> (
      match (split (fun p -> p.x = v), give v) with
      | (_ :: _, pending), _ -> specialize pending e
      | _, (Some taken, extra, rest) ->
          stop extra (Drop_taken (v, taken, specialize rest e))
      | _ -> Drop (v, specialize pending e))
  | Dup (v, e) -> Dup (v, specialize pending e)
  | Free_token (v, e) -> Free_token (v, specialize pending e)
  | If (tests, yes, no) ->
      let tested = test_vars tests in
      let blocked, pending = split (fun p -> List.mem p.x tested) in
      stop blocked (If (tests, specialize pending yes, specialize pending no))
  | Join (x, e, rest) ->
      stop pending (Join (x, specialize [] e, specialize [] rest))
  | Drop_taken _ | Jump _ | Return _ | Tail _ | Loop _ | Unreachable ->
      stop pending e

(* Reuse in place: a token whose cell a test showed to be of the
   constructor allocated keeps the cell's header, and the fields that
   already hold the value allocated: a field read back from the cell, or the
   constructor without fields a test found there. *)
type known = {
  tokens : (var * var) list;
  reads : (var * (var * int)) list;
  tags : (var * int) list;
  values : ((var * int) * atom) list;
}

let rec in_place known e =
  let continue = in_place known in
  match e with
  | Let (x, (Alloc ({ tag; args; token = Some token } as alloc) as rhs), body)
    ->
      let rhs =
        match List.assoc_opt token.var known.tokens with
        | Some cell when List.assoc_opt cell known.tags = Some tag ->
            let held i a =
              (match a with
                | Var v -> List.assoc_opt v known.reads = Some (cell, i)
                | Static _ -> false)
              || List.assoc_opt (cell, i) known.values = Some a
            in
            let kept =
              List.concat
                (List.mapi (fun i a -> if held i a then [ i ] else []) args)
            in
            Alloc { alloc with token = Some { token with kept = Some kept } }
        | _ -> rhs
      in
      Let (x, rhs, continue body)
  | Let (x, (Reuse (cell, _) as rhs), body) ->
      Let
        (x, rhs, in_place { known with tokens = (x, cell) :: known.tokens } body)
  | Let (x, (Field { path = cell, [ i ]; _ } as rhs), body) ->
      Let
        ( x,
          rhs,
          in_place { known with reads = (x, (cell, i)) :: known.reads } body )
  | Let (x, rhs, body) -> Let (x, rhs, continue body)
  | If (tests, yes, no) ->
      let learn known = function
        | (cell, []), Tag (tag, (Sole_cell | Cell)) ->
            { known with tags = (cell, tag) :: known.tags }
        | (cell, []), Cons -> { known with tags = (cell, 0) :: known.tags }
        | (cell, [ i ]), Tag (tag, Immediate) ->
            {
              known with
              values =
                ((cell, i), Static (Lower_state.enum tag)) :: known.values;
            }
        | _ -> known
      in
      If (tests, in_place (List.fold_left learn known tests) yes, continue no)
  | Join (x, e, rest) -> Join (x, continue e, continue rest)
  | Dup (v, e) -> Dup (v, continue e)
  | Drop (v, e) -> Drop (v, continue e)
  | Drop_taken (v, taken, e) -> Drop_taken (v, taken, continue e)
  | Free_token (v, e) -> Free_token (v, continue e)
  | Jump _ | Return _ | Tail _ | Loop _ | Unreachable -> e

let fn st (f : fn) =
  List.iter (fun p -> Hashtbl.replace st.lent p ()) f.borrowed;
  let unboxed = List.map fst f.unboxed in
  let owned =
    Vars.diff (Vars.of_list f.params) (Vars.of_list (f.borrowed @ unboxed))
  in
  let scalars = List.map fst (scalars st.returns f.body) in
  let st =
    { st with self = borrows f; scalars = Vars.of_list (unboxed @ scalars) }
  in
  let body = specialize [] (go st owned Vars.empty IMap.empty f.body) in
  let known = { tokens = []; reads = []; tags = []; values = [] } in
  { f with body = in_place known body }

let program ~fresh fns =
  let by_name = Hashtbl.create 64 in
  List.iter
    (fun (f : fn) ->
      if f.borrowed <> [] then Hashtbl.replace by_name f.name (borrows f))
    fns;
  let st =
    {
      tokens = Hashtbl.create 16;
      lent = Hashtbl.create 16;
      fresh;
      borrows = by_name;
      returns = returns fns;
      self = [];
      scalars = Vars.empty;
    }
  in
  List.map (fn st) fns
