(* Unboxed Float and Int arithmetic inside a function body. [Lower] gives
   each Float or Int operation a boxed result; here an arithmetic result
   stays in a C double or int64_t, and arithmetic and comparisons read
   those. A scalar is boxed where a boxed value is needed (an argument, a
   field, a capture, a returned or joined value), at most once on each path,
   and a boxed value that arithmetic reads is unboxed once on each path. *)

open Ir
module IMap = Map.Make (Int)

(* A runtime function with a form on C scalars: that form's name, the
   scalar each argument passes as, if any, and the scalar it returns, if
   any. *)
type form = string * scalar option list * scalar option

let operations scalar names ~returns : (string * form) list =
  let prefix, unboxed =
    match scalar with
    | Double -> ("sr_float_", "sr_double_")
    | Int64 -> ("sr_int_", "sr_int64_")
  in
  List.map
    (fun op ->
      ( prefix ^ op,
        ( unboxed ^ op,
          [ Some scalar; Some scalar ],
          if returns then Some scalar else None ) ))
    names

let arithmetic =
  List.concat_map
    (fun scalar ->
      operations scalar [ "add"; "sub"; "mul"; "div"; "rem" ] ~returns:true)
    [ Double; Int64 ]

let comparisons =
  List.concat_map
    (fun scalar ->
      operations scalar
        [ "lt"; "le"; "gt"; "ge"; "compare"; "equal"; "not_equal" ]
        ~returns:false)
    [ Double; Int64 ]

let reader = function Double -> "sr_double" | Int64 -> "sr_int"
let boxer = function Double -> "sr_mkfloat" | Int64 -> "sr_mkint"

(* [unboxed]: a boxed variable to the scalar read from it; [boxed]: a scalar
   to its box. *)
type env = { unboxed : var IMap.t; boxed : var IMap.t }

(* [settled]: the functions that never return a pending tail call;
   [signatures]: the scalar each known function takes in each position and
   returns; [forms]: the runtime functions with a form on scalars;
   [returns] and [self]: what the function being unboxed returns and
   takes. *)
type st = {
  fresh : unit -> var;
  literal : string -> string option;
  forms : (string, form) Hashtbl.t;
  scalars : (var, scalar) Hashtbl.t;
  settled : string -> bool;
  signatures : (string, scalar option list * scalar option) Hashtbl.t;
  returns : scalar option;
  self : scalar option list;
}

let scalar_of st = function
  | Var v -> Hashtbl.find_opt st.scalars v
  | Static _ -> None

(* [atom] as a scalar of [Some scalar], read at most once on each path, or
   boxed for [None], boxed at most once on each path. *)
let one st env kind atom k =
  match (kind, atom) with
  | Some _, Var v when Hashtbl.mem st.scalars v -> k env atom
  | Some _, Var v when IMap.mem v env.unboxed ->
      k env (Var (IMap.find v env.unboxed))
  | Some _, Static s when Option.is_some (st.literal s) ->
      k env (Static (Option.get (st.literal s)))
  | Some scalar, _ ->
      let d = st.fresh () in
      Hashtbl.replace st.scalars d scalar;
      let env =
        match atom with
        | Var v -> { env with unboxed = IMap.add v d env.unboxed }
        | Static _ -> env
      in
      Let
        ( d,
          Unboxed { name = reader scalar; args = [ atom ]; scalar },
          k env (Var d) )
  | None, Var d -> (
      match (scalar_of st atom, IMap.find_opt d env.boxed) with
      | None, _ -> k env atom
      | Some _, Some b -> k env (Var b)
      | Some scalar, None ->
          let b = st.fresh () in
          let env = { env with boxed = IMap.add d b env.boxed } in
          Let
            ( b,
              Prim
                {
                  name = boxer scalar;
                  args = [ atom ];
                  borrows = true;
                  array = false;
                },
              k env (Var b) ))
  | None, Static _ -> k env atom

(* Each of [atoms] as its kind in [kinds] wants it; boxed past the end of
   [kinds]. *)
let rec pass st env kinds atoms k =
  match atoms with
  | [] -> k env []
  | atom :: rest ->
      let kind, kinds =
        match kinds with kind :: kinds -> (kind, kinds) | [] -> (None, [])
      in
      one st env kind atom (fun env a ->
          pass st env kinds rest (fun env args -> k env (a :: args)))

let boxed st env atoms k = pass st env [] atoms k

let signature st name =
  Option.value (Hashtbl.find_opt st.signatures name) ~default:([], None)

let returned st env a =
  pass st env [ st.returns ] [ a ] (fun _ atoms -> Return (List.hd atoms))

let boxed_rhs st env rhs k =
  let with_atoms atoms make =
    boxed st env atoms (fun env atoms -> k env (make atoms))
  in
  match rhs with
  | Atom a -> with_atoms [ a ] (fun atoms -> Atom (List.hd atoms))
  | Call (f, args) ->
      with_atoms (f :: args) (fun atoms -> Call (List.hd atoms, List.tl atoms))
  | Known (name, form, args) ->
      with_atoms args (fun args -> Known (name, form, args))
  | Prim prim -> with_atoms prim.args (fun args -> Prim { prim with args })
  | Alloc alloc -> with_atoms alloc.args (fun args -> Alloc { alloc with args })
  | Closure closure ->
      with_atoms closure.captures (fun captures ->
          Closure { closure with captures })
  | Unboxed _ | Field _ | Captured _ | Member _ | Reuse _ -> k env rhs

(* An Int pattern on a variable already read as an int64_t tests that. *)
let test env = function
  | (v, []), (Int _ as literal) when IMap.mem v env.unboxed ->
      ((IMap.find v env.unboxed, []), literal)
  | test -> test

let rec expr st env = function
  | Let (x, Known (name, form, args), body) ->
      let kinds, returns = signature st name in
      Option.iter (Hashtbl.replace st.scalars x) returns;
      pass st env kinds args (fun env args ->
          Let (x, Known (name, form, args), expr st env body))
  | Let (x, Prim ({ name; args; _ } as prim), body)
    when Hashtbl.mem st.forms name ->
      let name, kinds, result = Hashtbl.find st.forms name in
      Option.iter (Hashtbl.replace st.scalars x) result;
      pass st env kinds args (fun env args ->
          let rhs =
            match result with
            | Some scalar -> Unboxed { name; args; scalar }
            | None -> Prim { prim with name; args }
          in
          Let (x, rhs, expr st env body))
  | Let (x, rhs, body) ->
      boxed_rhs st env rhs (fun env rhs -> Let (x, rhs, expr st env body))
  | If (tests, yes, no) ->
      If (List.map (test env) tests, expr st env yes, expr st env no)
  | Join (x, e, rest) -> Join (x, expr st env e, expr st env rest)
  | Jump a -> boxed st env [ a ] (fun _ atoms -> Jump (List.hd atoms))
  | Return a -> returned st env a
  | Tail (Known (name, form, args)) when st.settled name ->
      let kinds, _ = signature st name in
      pass st env kinds args (fun _ args -> Tail (Known (name, form, args)))
  | Tail call -> boxed_rhs st env call (fun _ call -> Tail call)
  | Loop args -> pass st env st.self args (fun _ args -> Loop args)
  | Unreachable -> Unreachable
  | Dup (v, e) -> Dup (v, expr st env e)
  | Drop (v, e) -> Drop (v, expr st env e)
  | Drop_taken (v, taken, e) -> Drop_taken (v, taken, expr st env e)
  | Free_token (v, e) -> Free_token (v, expr st env e)

let kinds (f : fn) = List.map (fun p -> List.assoc_opt p f.unboxed) f.params

let rhs_atoms = function
  | Atom a -> [ a ]
  | Call (f, args) -> f :: args
  | Known (_, _, args)
  | Prim { args; _ }
  | Unboxed { args; _ }
  | Alloc { args; _ }
  | Closure { captures = args; _ } ->
      args
  | Field _ | Captured _ | Member _ | Reuse _ -> []

let rec atoms acc = function
  | Let (_, rhs, e) -> atoms (rhs_atoms rhs @ acc) e
  | If (_, a, b) | Join (_, a, b) -> atoms (atoms acc a) b
  | Jump a | Return a -> a :: acc
  | Tail rhs -> rhs_atoms rhs @ acc
  | Loop args -> args @ acc
  | Unreachable -> acc
  | Dup (_, e) | Drop (_, e) | Drop_taken (_, _, e) | Free_token (_, e) ->
      atoms acc e

(* A scalar result only for a function that never returns a pending tail
   call, since the trampoline passes boxed values, and whose closure is
   never a value: boxing the result after the call would keep the closure's
   code off a C tail call and grow the stack of a recursion through it. A
   direct tail call stays a C tail call: a function and the function it
   calls so return the same, both scalar or both boxed. *)
let program ~fresh ~literal ~foreign fns =
  let settled = settled fns in
  let values = Hashtbl.create 256 in
  List.iter
    (fun (f : fn) ->
      List.iter (fun a -> Hashtbl.replace values a ()) (atoms [] f.body))
    fns;
  let returns = Hashtbl.create 256 in
  List.iter
    (fun (f : fn) ->
      if
        settled f.name
        && not (Hashtbl.mem values (Static (Lower_state.closure_of f.name)))
      then Hashtbl.replace returns f.name f.returns)
    fns;
  let result name = Option.join (Hashtbl.find_opt returns name) in
  let rec agree () =
    let changed = ref false in
    List.iter
      (fun (f : fn) ->
        List.iter
          (function
            | Some callee when settled callee && result f.name <> result callee
              ->
                Hashtbl.replace returns f.name None;
                Hashtbl.replace returns callee None;
                changed := true
            | _ -> ())
          (tail_calls [] f.body))
      fns;
    if !changed then agree ()
  in
  agree ();
  let fns = List.map (fun (f : fn) -> { f with returns = result f.name }) fns in
  let signatures = Hashtbl.create 64 in
  List.iter
    (fun (f : fn) ->
      if f.unboxed <> [] || f.returns <> None then
        Hashtbl.replace signatures f.name (kinds f, f.returns))
    fns;
  let forms = Hashtbl.create 64 in
  List.iter
    (fun (name, form) -> Hashtbl.replace forms name form)
    (arithmetic @ comparisons @ foreign);
  List.map
    (fun (f : fn) ->
      let scalars = Hashtbl.create 16 in
      List.iter (fun (p, s) -> Hashtbl.replace scalars p s) f.unboxed;
      let st =
        {
          fresh;
          literal;
          forms;
          scalars;
          settled;
          signatures;
          returns = f.returns;
          self = kinds f;
        }
      in
      {
        f with
        body = expr st { unboxed = IMap.empty; boxed = IMap.empty } f.body;
      })
    fns
