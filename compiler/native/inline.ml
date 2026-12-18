(* Inlining of small non-recursive functions, on [Ir] before [Unbox] and
   reference counting. Function values whose code is known are tracked
   through the body:

     closure, static closure  --call with all arguments-->  known call
     partial application      --call with the rest-------->  known call

   A known call made that way, or one that passes a known function value, is
   replaced by a copy of the function's body when the body has at most
   [max_size] nodes and the function cannot reach itself; each caller may
   copy at most [budget] nodes. So [compose (add i) scale x] becomes the
   bodies of [add] and of the lambda, and the partial application and the
   closure, no longer used, are not built. Other known calls stay calls: a
   copied body moves the reuse of cells, which can make it worse. *)

open Ir

let max_size = 24
let budget = 96

(* A function value: [fn] applied to [args] so far; a closure's code also
   takes the closure, [self], whose captures may be known. *)
type value = {
  fn : fn;
  self : atom option;
  captures : atom list option;
  args : atom list;
}

type st = {
  fresh : unit -> var;
  fns : (string, fn) Hashtbl.t;
  recursive : string -> bool;
  values : (var, value) Hashtbl.t;
  mutable budget : int;
  caller : string;
}

let rec size = function
  | Let (_, _, e)
  | Dup (_, e)
  | Drop (_, e)
  | Drop_taken (_, _, e)
  | Free_token (_, e) ->
      1 + size e
  | If (_, a, b) | Join (_, a, b) -> 1 + size a + size b
  | Jump _ | Return _ | Tail _ | Loop _ | Unreachable -> 1

let arity (f : fn) =
  match f.form with
  | Direct -> List.length f.params
  | Code -> List.length f.params - 1

let static_fn fns s =
  let prefix = "(V)&" and suffix = "_clo" in
  let lp = String.length prefix and ls = String.length suffix in
  let n = String.length s in
  if n > lp + ls && String.starts_with ~prefix s && String.ends_with ~suffix s
  then Hashtbl.find_opt fns (String.sub s lp (n - lp - ls))
  else None

let referenced fns (f : fn) =
  let atoms acc list =
    List.fold_left
      (fun acc -> function
        | Static s -> (
            match static_fn fns s with Some g -> g.name :: acc | None -> acc)
        | Var _ -> acc)
      acc list
  in
  let rhs acc = function
    | Known (name, _, args) -> atoms (name :: acc) args
    | Closure { code; captures; _ } -> atoms (code :: acc) captures
    | Call (f, args) -> atoms acc (f :: args)
    | Atom a -> atoms acc [ a ]
    | Prim { args; _ } | Unboxed { args; _ } | Alloc { args; _ } ->
        atoms acc args
    | Field _ | Captured _ | Member _ | Reuse _ -> acc
  in
  let rec go acc = function
    | Let (_, r, e) -> go (rhs acc r) e
    | Tail r -> rhs acc r
    | If (_, a, b) | Join (_, a, b) -> go (go acc a) b
    | Dup (_, e) | Drop (_, e) | Drop_taken (_, _, e) | Free_token (_, e) ->
        go acc e
    | Loop _ -> f.name :: acc
    | Jump _ | Return _ | Unreachable -> acc
  in
  go [] f.body

(* Whether a function can reach itself through the functions its body names. *)
let recursion fns =
  let edges = Hashtbl.create 256 in
  let successors name =
    match Hashtbl.find_opt edges name with
    | Some names -> names
    | None ->
        let names =
          match Hashtbl.find_opt fns name with
          | Some f -> referenced fns f
          | None -> []
        in
        Hashtbl.replace edges name names;
        names
  in
  let memo = Hashtbl.create 256 in
  fun name ->
    match Hashtbl.find_opt memo name with
    | Some r -> r
    | None ->
        let seen = Hashtbl.create 64 in
        let rec reaches = function
          | [] -> false
          | n :: rest when Hashtbl.mem seen n -> reaches rest
          | n :: rest ->
              n = name
              ||
              (Hashtbl.add seen n ();
               reaches (successors n @ rest))
        in
        let r = reaches (successors name) in
        Hashtbl.replace memo name r;
        r

(* A [Return] or [Tail] inside the body of a [Join] leaves the function from
   the middle of a value; copied where the call's result is jumped to, it
   would jump to the inner join instead. *)
let rec exits_in_join ~inner = function
  | Let (_, _, e)
  | Dup (_, e)
  | Drop (_, e)
  | Drop_taken (_, _, e)
  | Free_token (_, e) ->
      exits_in_join ~inner e
  | If (_, a, b) -> exits_in_join ~inner a || exits_in_join ~inner b
  | Join (_, e, rest) ->
      exits_in_join ~inner:true e || exits_in_join ~inner rest
  | Return _ | Tail _ -> inner
  | Jump _ | Loop _ | Unreachable -> false

(* The variables a body uses where a [Static] cannot stand. *)
let rec var_uses acc = function
  | Let (_, r, e) ->
      let acc =
        match r with
        | Field { path = v, _; _ }
        | Captured (v, _)
        | Member (v, _)
        | Reuse (v, _) ->
            v :: acc
        | _ -> acc
      in
      var_uses acc e
  | If (tests, a, b) -> var_uses (var_uses (test_vars tests @ acc) a) b
  | Join (_, a, b) -> var_uses (var_uses acc a) b
  | Dup (v, e) | Drop (v, e) | Drop_taken (v, _, e) | Free_token (v, e) ->
      var_uses (v :: acc) e
  | Jump _ | Return _ | Tail _ | Loop _ | Unreachable -> acc

type mode = Tail_call | Jumped

(* A copy of [f]'s body with fresh variables, its parameters bound to
   [args]; where the call's result is jumped to, its returns jump. *)
let instantiate st (f : fn) ~captures args mode =
  let names = Hashtbl.create 32 in
  let rename v = Option.value (Hashtbl.find_opt names v) ~default:(Var v) in
  let var v = match rename v with Var v -> v | Static _ -> assert false in
  let atom = function Var v -> rename v | a -> a in
  let atoms = List.map atom in
  let bind x =
    let y = st.fresh () in
    Hashtbl.replace names x (Var y);
    y
  in
  let path (v, indexes) = (var v, indexes) in
  let rhs = function
    | Atom a -> Atom (atom a)
    | Call (f, args) -> Call (atom f, atoms args)
    | Known (name, form, args) -> Known (name, form, atoms args)
    | Prim p -> Prim { p with args = atoms p.args }
    | Unboxed u -> Unboxed { u with args = atoms u.args }
    | Alloc a ->
        Alloc
          {
            a with
            args = atoms a.args;
            token = Option.map (fun t -> { t with var = var t.var }) a.token;
          }
    | Field f -> Field { f with path = path f.path }
    | Captured (v, i) -> Captured (var v, i)
    | Member (v, i) -> Member (var v, i)
    | Closure c -> Closure { c with captures = atoms c.captures }
    | Reuse (v, taken) -> Reuse (var v, taken)
  in
  let self =
    match f.form with Code -> Some (List.hd f.params) | Direct -> None
  in
  let needs_var = var_uses [] f.body in
  let substitute v = function
    | Static _ as a when List.mem v needs_var -> Some (bind v, a)
    | a ->
        Hashtbl.replace names v a;
        None
  in
  let rec copy = function
    | Let (x, Captured (s, i), e) when Some s = self && captures <> None -> (
        match substitute x (List.nth (Option.get captures) i) with
        | Some (y, a) -> Let (y, Atom a, copy e)
        | None -> copy e)
    | Let (x, r, e) ->
        let r = rhs r in
        let x = bind x in
        Let (x, r, copy e)
    | If (tests, a, b) ->
        If (List.map (fun (p, t) -> (path p, t)) tests, copy a, copy b)
    | Join (x, e, rest) ->
        let e = copy e in
        let x = bind x in
        Join (x, e, copy rest)
    | Jump a -> Jump (atom a)
    | Return a -> (
        match mode with Tail_call -> Return (atom a) | Jumped -> Jump (atom a))
    | Tail r -> (
        match mode with
        | Tail_call -> Tail (rhs r)
        | Jumped ->
            let t = st.fresh () in
            Let (t, rhs r, Jump (Var t)))
    | Loop _ ->
        invalid_arg "Inline.instantiate: a loop in a non-recursive function"
    | Unreachable -> Unreachable
    | Dup _ | Drop _ | Drop_taken _ | Free_token _ ->
        invalid_arg "Inline.instantiate: reference counting before Perceus"
  in
  let bindings =
    List.filter_map (fun (p, a) -> substitute p a) (List.combine f.params args)
  in
  List.fold_right (fun (y, a) e -> Let (y, Atom a, e)) bindings (copy f.body)

let value_of st = function
  | Var v -> Hashtbl.find_opt st.values v
  | Static s -> (
      match static_fn st.fns s with
      | Some fn ->
          let self =
            match fn.form with Code -> Some (Static s) | Direct -> None
          in
          Some { fn; self; captures = Some []; args = [] }
      | None -> None)

(* A call of a known function value with all its arguments becomes a known
   call; [None] when the value is not known or not saturated. *)
let saturate st f args =
  match value_of st f with
  | Some v when List.length v.args + List.length args = arity v.fn ->
      Some (Known (v.fn.name, v.fn.form, Option.to_list v.self @ v.args @ args))
  | _ -> None

let inlinable st name mode =
  match Hashtbl.find_opt st.fns name with
  | Some f ->
      let n = size f.body in
      if
        n <= max_size && n <= st.budget
        && (mode = Tail_call || not (exits_in_join ~inner:false f.body))
        && not (st.recursive name)
      then (
        st.budget <- st.budget - n;
        Some f)
      else None
  | None -> None

let captures_of st (f : fn) args =
  match (f.form, args) with
  | Code, self :: _ -> (
      match value_of st self with Some v -> v.captures | None -> None)
  | _ -> None

(* The known call a call becomes, and whether copying its function's body
   pays: it is a call of a function value, or it passes one. *)
let known st = function
  | Call (f, args) as r -> (
      match saturate st f args with Some r -> (r, true) | None -> (r, false))
  | Known (_, _, args) as r ->
      (r, List.exists (fun a -> Option.is_some (value_of st a)) args)
  | r -> (r, false)

let rec simplify st e =
  match e with
  | Let (x, r, body) -> (
      let r, pays = known st r in
      match (inline st r ~pays Jumped, body) with
      | Some inlined, Jump (Var t) when t = x -> inlined
      | Some inlined, _ -> (
          match splice st x body inlined with
          | Some e -> e
          | None -> Join (x, inlined, simplify st body))
      | None, _ -> bind st x r body)
  | Tail r -> (
      let r, pays = known st r in
      match (inline st r ~pays Tail_call, r) with
      | Some inlined, _ -> inlined
      | None, Known (name, _, args) when name = st.caller -> Loop args
      | None, _ -> Tail r)
  | If (tests, a, b) -> If (tests, simplify st a, simplify st b)
  | Join (x, a, b) -> Join (x, simplify st a, simplify st b)
  | Jump _ | Return _ | Loop _ | Unreachable | Dup _ | Drop _ | Drop_taken _
  | Free_token _ ->
      e

and bind st x r body =
  let pure = record st x r in
  let body = simplify st body in
  if pure && not (Vars.mem x (free body)) then body else Let (x, r, body)

(* A copied body without branches binds its result to [x] itself, without a
   join, which would box an unboxed result. *)
and splice st x body = function
  | Let (v, r, Jump (Var t)) when t = v -> Some (bind st x r body)
  | Let (v, r, e) -> Option.map (fun e -> Let (v, r, e)) (splice st x body e)
  | Jump a -> Some (bind st x (Atom a) body)
  | _ -> None

(* The simplified copy of the body of a call's function, when it is inlined. *)
and inline st r ~pays mode =
  match r with
  | Known (name, _, args) when pays ->
      Option.map
        (fun f ->
          simplify st
            (instantiate st f ~captures:(captures_of st f args) args mode))
        (inlinable st name mode)
  | _ -> None

(* Records what [x] holds when it is a function value; true when building it
   has no effect but an allocation, so that it can go if unused. *)
and record st x = function
  | Atom a ->
      Option.iter (Hashtbl.replace st.values x) (value_of st a);
      true
  | Closure { code; captures; _ } -> (
      match Hashtbl.find_opt st.fns code with
      | Some fn ->
          Hashtbl.replace st.values x
            { fn; self = Some (Var x); captures = Some captures; args = [] };
          true
      | None -> true)
  | Call (f, args) -> (
      match value_of st f with
      | Some v when List.length v.args + List.length args < arity v.fn ->
          Hashtbl.replace st.values x { v with args = v.args @ args };
          true
      | _ -> false)
  | _ -> false

let program ~fresh fns =
  let table = Hashtbl.create 256 in
  List.iter (fun (f : fn) -> Hashtbl.replace table f.name f) fns;
  let recursive = recursion table in
  let values = Hashtbl.create 256 in
  List.map
    (fun (f : fn) ->
      let st =
        { fresh; fns = table; recursive; values; budget; caller = f.name }
      in
      { f with body = simplify st f.body })
    fns
