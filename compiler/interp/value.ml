(* Tree-walking interpreter over the typed tree.

   A function value takes its arguments as a list and answers with an
   [outcome]: a call in tail position comes back as [Call] instead of
   running, and [run] loops over those, so tail calls do not grow the
   stack. A [try] that fails raises [Return], which the body of the
   innermost running function catches; a tail call has left that body
   already, so the handler sits inside the loop.

     run (Call (f, args)) --> body of f --> Done v ------------> v
                       ^                \-> Call (g, args') --+
                       +--------------------------------------+ *)

type value =
  | Int of int64
  | Float of float
  | Text of string
  | Bytes of string
  | Unit
  | Tuple of value list
  | List of value list
  | Data of {
      name : string;
      tag : int;
      fields : string list;
      arguments : value list;
    }
  | Function of int * (value list -> outcome)
  (* A member with no parameters is evaluated at each lookup. *)
  | Dictionary of (string -> value)
  | Handler of { capability : string; operations : string -> value }

and outcome = Done of value | Call of value * value list

exception Return of value

module Env = Map.Make (String)

(* The constructors of the loaded program by name, as the checker numbered
   them, so the values the runtime builds match what patterns test. *)
let constructors : (string, Typed.constructor) Hashtbl.t = Hashtbl.create 64

let std name arity =
  match Hashtbl.find_opt constructors name with
  | Some { tag; arity = found; fields; _ } when found = arity ->
      fun arguments -> Data { name; tag; fields; arguments }
  | _ ->
      failwith
        (Printf.sprintf
           "the standard library has no constructor %s of %d arguments" name
           arity)

let constant name = std name 0 []

let unary name =
  let make = std name 1 in
  fun value -> make [ value ]

let false_ = ref Unit
let true_ = ref Unit
let nothing = ref Unit
let just = ref Fun.id
let ok = ref Fun.id
let err = ref Fun.id

let set_prelude () =
  false_ := constant "Prelude.False";
  true_ := constant "Prelude.True";
  nothing := constant "Prelude.Nothing";
  just := unary "Prelude.Just";
  ok := unary "Prelude.Ok";
  err := unary "Prelude.Err"

let bool b = if b then !true_ else !false_

let truth value =
  match (value, !true_) with
  | Data { tag; _ }, Data { tag = true_tag; _ } -> tag = true_tag
  | _ -> assert false

let rec split count list =
  match (count, list) with
  | 0, _ | _, [] -> ([], list)
  | _, head :: rest ->
      let taken, left = split (count - 1) rest in
      (head :: taken, left)

let rec run = function
  | Done value -> value
  | Call (Function (arity, body), arguments) ->
      let given = List.length arguments in
      if given = arity then run (body arguments)
      else if given < arity then
        Function (arity - given, fun rest -> body (arguments @ rest))
      else
        let now, later = split arity arguments in
        run (Call (run (body now), later))
  | Call _ -> invalid_arg "Interp.run: not a function"

let apply f arguments = run (Call (f, arguments))

let member value name =
  match value with
  | Dictionary members | Handler { operations = members; _ } -> members name
  | _ -> assert false

let named name list =
  snd (List.find (fun (key, _) -> String.equal key name) list)

let field value name =
  match value with
  | Data { fields; arguments; _ } ->
      List.assoc name (List.combine fields arguments)
  | _ -> assert false
