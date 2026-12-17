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
   drops them on its way out. *)

open Ir
module IMap = Map.Make (Int)

type state = { tokens : (var, unit) Hashtbl.t; fresh : unit -> var }

let uses = function
  | Prim { borrows = true; args; _ } -> ([], atom_vars args)
  | Field { path = v, _; _ } | Captured (v, _) | Member (v, _) -> ([], [ v ])
  | rhs -> (rhs_vars rhs, [])

let drop st v e =
  if Hashtbl.mem st.tokens v then Free_token (v, e) else Drop (v, e)

(* Gives [token] to the first allocation of [count] fields on each path. *)
let rec assign token count = function
  | Let (x, Alloc ({ token = None; args; _ } as alloc), body)
    when List.length args = count ->
      Some (Let (x, Alloc { alloc with token = Some token }, body))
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
              Option.map (fun e -> (token, e)) (assign token count e)
          | _ -> None
        in
        match reused with
        | Some (token, e) ->
            Hashtbl.replace st.tokens token ();
            ( e,
              Vars.add token owned,
              (fun body -> Let (token, Reuse v, body)) :: releases )
        | None -> (e, owned, (fun body -> drop st v body) :: releases))
      (e, owned, []) dead
  in
  List.fold_left
    (fun body release -> release body)
    (step st owned borrowed shapes e)
    releases

and step st owned borrowed shapes = function
  | Let (x, rhs, body) ->
      let after = free body in
      let owned_uses, borrowed_uses = uses rhs in
      let available =
        Vars.filter
          (fun v -> not (Vars.mem v after || List.mem v borrowed_uses))
          owned
      in
      let dups, left = consume available owned_uses in
      let owned = Vars.diff owned (Vars.diff available left) in
      let shapes =
        match rhs with
        | Field { path = v, _ :: _; count } -> IMap.add v count shapes
        | _ -> shapes
      in
      wrap_dups dups
        (Let (x, rhs, go st (Vars.add x owned) borrowed shapes body))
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
  | Return a ->
      let leaving = Vars.diff borrowed (Vars.of_list (atom_vars [ a ])) in
      Vars.fold (fun v e -> drop st v e) leaving (Return a)
  | (Tail _ | Loop _) as call ->
      let occurrences =
        match call with
        | Tail (f, args) -> atom_vars (f :: args)
        | Loop args -> atom_vars args
        | _ -> []
      in
      let dups, leaving = consume (Vars.union owned borrowed) occurrences in
      wrap_dups dups (Vars.fold (fun v e -> drop st v e) leaving call)
  | Unreachable -> Unreachable
  | (Dup _ | Drop _ | Free_token _) as e -> e

let fn st (f : fn) =
  { f with body = go st (Vars.of_list f.params) Vars.empty IMap.empty f.body }

let program ~fresh fns =
  let st = { tokens = Hashtbl.create 16; fresh } in
  List.map (fn st) fns
