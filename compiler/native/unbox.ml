(* Unboxed Float arithmetic inside a function body. [Lower] gives each Float
   operation a boxed result; here an arithmetic result stays in a C double,
   and arithmetic and comparisons read doubles. A double is boxed where a
   boxed value is needed (an argument, a field, a capture, a returned or
   joined value), at most once on each path, and a boxed Float that
   arithmetic reads is unboxed once on each path. *)

open Ir
module IMap = Map.Make (Int)

let arithmetic =
  List.map
    (fun op -> ("vx_float_" ^ op, "vx_double_" ^ op))
    [ "add"; "sub"; "mul"; "div"; "rem" ]

let comparisons =
  List.map
    (fun op -> ("vx_float_" ^ op, "vx_double_" ^ op))
    [ "lt"; "le"; "gt"; "ge"; "compare" ]

(* [unboxed]: a boxed variable to the double read from it; [boxed]: a double
   to its box. *)
type env = { unboxed : var IMap.t; boxed : var IMap.t }

type st = {
  fresh : unit -> var;
  literal : string -> string option;
  doubles : (var, unit) Hashtbl.t;
}

let is_double st = function
  | Var v -> Hashtbl.mem st.doubles v
  | Static _ -> false

let rec unboxed st env atoms k =
  match atoms with
  | [] -> k env []
  | atom :: rest -> (
      let next env a =
        unboxed st env rest (fun env args -> k env (a :: args))
      in
      match atom with
      | Var v when Hashtbl.mem st.doubles v -> next env atom
      | Var v when IMap.mem v env.unboxed ->
          next env (Var (IMap.find v env.unboxed))
      | Static s when Option.is_some (st.literal s) ->
          next env (Static (Option.get (st.literal s)))
      | _ ->
          let d = st.fresh () in
          Hashtbl.replace st.doubles d ();
          let env =
            match atom with
            | Var v -> { env with unboxed = IMap.add v d env.unboxed }
            | Static _ -> env
          in
          Let
            ( d,
              Unboxed { name = "vx_double"; args = [ atom ] },
              next env (Var d) ))

let rec boxed st env atoms k =
  match atoms with
  | [] -> k env []
  | atom :: rest -> (
      let next env a = boxed st env rest (fun env args -> k env (a :: args)) in
      match atom with
      | Var d when is_double st atom -> (
          match IMap.find_opt d env.boxed with
          | Some b -> next env (Var b)
          | None ->
              let b = st.fresh () in
              let env = { env with boxed = IMap.add d b env.boxed } in
              Let
                ( b,
                  Prim
                    {
                      name = "vx_mkfloat";
                      args = [ atom ];
                      borrows = true;
                      array = false;
                    },
                  next env (Var b) ))
      | _ -> next env atom)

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

let rec expr st env = function
  | Let (x, Prim { name; args; _ }, body) when List.mem_assoc name arithmetic ->
      Hashtbl.replace st.doubles x ();
      unboxed st env args (fun env args ->
          Let
            ( x,
              Unboxed { name = List.assoc name arithmetic; args },
              expr st env body ))
  | Let (x, Prim ({ name; args; _ } as prim), body)
    when List.mem_assoc name comparisons ->
      unboxed st env args (fun env args ->
          Let
            ( x,
              Prim { prim with name = List.assoc name comparisons; args },
              expr st env body ))
  | Let (x, rhs, body) ->
      boxed_rhs st env rhs (fun env rhs -> Let (x, rhs, expr st env body))
  | If (tests, yes, no) -> If (tests, expr st env yes, expr st env no)
  | Join (x, e, rest) -> Join (x, expr st env e, expr st env rest)
  | Jump a -> boxed st env [ a ] (fun _ atoms -> Jump (List.hd atoms))
  | Return a -> boxed st env [ a ] (fun _ atoms -> Return (List.hd atoms))
  | Tail call -> boxed_rhs st env call (fun _ call -> Tail call)
  | Loop args -> boxed st env args (fun _ args -> Loop args)
  | Unreachable -> Unreachable
  | Dup (v, e) -> Dup (v, expr st env e)
  | Drop (v, e) -> Drop (v, expr st env e)
  | Drop_taken (v, taken, e) -> Drop_taken (v, taken, expr st env e)
  | Free_token (v, e) -> Free_token (v, expr st env e)

let fn ~fresh ~literal (f : fn) =
  let st = { fresh; literal; doubles = Hashtbl.create 16 } in
  { f with body = expr st { unboxed = IMap.empty; boxed = IMap.empty } f.body }
