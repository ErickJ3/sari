open Ast
open Printf

type shape = Int | Float | Bool | Unit | Text | Bytes | Maybe of shape
type trust = Trusted_pure | Operation of string

type t = {
  id : string;
  symbol : string;
  trust : trust;
  arguments : shape list;
  result : shape;
}

(* The C functions reviewed as pure for every argument, with the one type
   each may be bound at. *)
let trusted_pure =
  [
    ("sqrt", ([ Float ], Float));
    ("sr_host_is_nan", ([ Float ], Bool));
    ("sr_host_float_of_int", ([ Int ], Float));
    ("sr_host_round", ([ Float ], Maybe Int));
    ("sr_host_floor", ([ Float ], Maybe Int));
    ("sr_host_ceil", ([ Float ], Maybe Int));
    ("sr_host_fixed", ([ Int; Float ], Text));
  ]

let rec show_shape = function
  | Int -> "Int"
  | Float -> "Float"
  | Bool -> "Bool"
  | Unit -> "()"
  | Text -> "Text"
  | Bytes -> "Bytes"
  | Maybe shape -> "Maybe " ^ show_shape shape

let show_shapes (arguments, result) =
  String.concat " -> " (List.map show_shape (arguments @ [ result ]))

let rec contains_error type_ =
  match Types.repr type_ with
  | Error -> true
  | App (left, right) | Arrow (left, right) ->
      contains_error left || contains_error right
  | Tuple types -> List.exists contains_error types
  | Var _ | Con _ | Rigid _ -> false

let check env trust (signature : signature) (symbol : name) type_ =
  let name = signature.value.subject.value in
  let exception Invalid in
  let reject span message =
    Resolve.report env span message;
    raise Invalid
  in
  let shape position span = function
    | Types.Con "Prelude.Int" -> Int
    | Con "Prelude.Float" -> Float
    | Con "Prelude.Bool" -> Bool
    | Con "Prelude.Text" -> Text
    | Con "Bytes.Bytes" -> Bytes
    | Con "()" -> Unit
    | App (Con "Prelude.Maybe", Con "Prelude.Int") when position = "result" ->
        Maybe Int
    | other ->
        let reason =
          match other with
          | Arrow _ -> "functions cannot cross the C boundary"
          | _ -> "this type cannot cross the C boundary"
        in
        reject span
          (sprintf "foreign %s of %s has type %s: %s" position name
             (Types.show other) reason)
  in
  let rec split index (source : type_) type_ =
    match (source.value, type_) with
    | Function_type (argument, rest), Types.Arrow (input, output) ->
        let input = shape (sprintf "argument %d" index) argument.span input in
        let arguments, result = split (index + 1) rest output in
        (input :: arguments, result)
    | _ when index = 1 ->
        reject source.span
          (sprintf "foreign %s needs a function type with at least one argument"
             name)
    | _ -> ([], shape "result" source.span type_)
  in
  try
    if contains_error type_ then raise Invalid;
    let arguments, result = split 1 signature.value.signature_type type_ in
    let owner =
      match trust with
      | Trusted_pure ->
          (match List.assoc_opt symbol.value trusted_pure with
          | None ->
              reject symbol.span
                (symbol.value ^ " is not approved for trusted_pure")
          | Some approved when approved <> (arguments, result) ->
              reject signature.value.signature_type.span
                (sprintf "%s must have type %s" symbol.value
                   (show_shapes approved))
          | Some _ -> ());
          env.module_.name
      | Operation capability -> capability
    in
    Some
      {
        id = owner ^ "." ^ name;
        symbol = symbol.value;
        trust;
        arguments;
        result;
      }
  with Invalid -> None
