(* The C of the pure foreign bindings of a program. A saturated call runs a
   binding's scalar form on unboxed Int and Float values; a function value
   runs its boxed wrapper, which borrows its arguments like the runtime's
   primitives. *)

open Foreign_binding

let boxed binding = "sr_foreign_" ^ binding.symbol

let scalar = function
  | Int -> Some Ir.Int64
  | Float -> Some Ir.Double
  | Bool | Unit | Text | Bytes -> None

let direct binding =
  scalar binding.result <> None
  && List.for_all (fun shape -> scalar shape <> None) binding.arguments

(* The C function itself when it takes and returns only Int and Float, a
   helper over it otherwise. *)
let scalar_form binding =
  if direct binding then binding.symbol else boxed binding ^ "_scalar"

(* The name, argument scalars and result scalar that [Unbox] calls. *)
let form binding =
  (scalar_form binding, List.map scalar binding.arguments, scalar binding.result)

let c_type = function
  | Some Ir.Double -> "double"
  | Some Int64 -> "int64_t"
  | None -> "V"

let parameters kinds =
  String.concat ", "
    (List.mapi (fun i kind -> Printf.sprintf "%s a%d" (c_type kind) i) kinds)

let helper binding =
  let arguments =
    List.concat
      (List.mapi
         (fun i shape ->
           match shape with
           | Int | Float -> [ Printf.sprintf "a%d" i ]
           | Bool -> [ Printf.sprintf "(a%d == SR_TRUE)" i ]
           | Unit -> []
           | Text | Bytes -> [ Foreign.c_type shape ])
         binding.arguments)
  in
  let call =
    Printf.sprintf "%s(%s)" binding.symbol (String.concat ", " arguments)
  in
  Printf.sprintf "static %s %s(%s) { return %s; }\n"
    (c_type (scalar binding.result))
    (scalar_form binding)
    (parameters (List.map scalar binding.arguments))
    (match binding.result with
    | Int | Float -> call
    | Bool -> "SR_BOOL(" ^ call ^ ")"
    | Unit -> "(" ^ call ^ ", SR_UNIT)"
    | Text | Bytes -> Foreign.c_type binding.result)

let wrapper binding =
  let arguments =
    List.mapi
      (fun i shape ->
        match scalar shape with
        | Some scalar -> Printf.sprintf "%s(a%d)" (Unbox.reader scalar) i
        | None -> Printf.sprintf "a%d" i)
      binding.arguments
  in
  let call =
    Printf.sprintf "%s(%s)" (scalar_form binding) (String.concat ", " arguments)
  in
  Printf.sprintf "static V %s(%s) { return %s; }\n" (boxed binding)
    (parameters (List.map (Fun.const None) binding.arguments))
    (match scalar binding.result with
    | Some scalar -> Printf.sprintf "%s(%s)" (Unbox.boxer scalar) call
    | None -> call)

let definitions bindings =
  let bindings = Foreign.distinct bindings in
  String.concat ""
    (Foreign.prototypes bindings
    :: List.map
         (fun binding ->
           (if direct binding then "" else helper binding) ^ wrapper binding)
         bindings)
