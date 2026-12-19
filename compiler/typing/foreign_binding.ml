open Ast
open Printf

type shape =
  | Int
  | Float
  | Bool
  | Unit
  | Text
  | Bytes
  | Vector of shape
  | Product of { name : string option; fields : (string * shape) list }
  | Maybe of shape
  | Result of shape * shape
  | Sum of { name : string; cases : (string * shape option) list }

type trust = Trusted_pure | Operation of string

type t = {
  id : string;
  symbol : string;
  trust : trust;
  arguments : shape list;
  result : shape;
}

let rec show_shape = function
  | Int -> "Int"
  | Float -> "Float"
  | Bool -> "Bool"
  | Unit -> "()"
  | Text -> "Text"
  | Bytes -> "Bytes"
  | Vector shape -> "List " ^ show_shape shape
  | Product { name = Some name; _ } -> Types.short name
  | Product { fields; _ } ->
      "("
      ^ String.concat ", "
          (List.map (fun (_, shape) -> show_shape shape) fields)
      ^ ")"
  | Maybe shape -> "Maybe " ^ show_shape shape
  | Result (ok, error) ->
      let payload =
        match ok with
        | Vector _ -> "(" ^ show_shape ok ^ ")"
        | _ -> show_shape ok
      in
      "Result " ^ payload ^ " " ^ show_shape error
  | Sum { name; _ } -> Types.short name

let show_shapes (arguments, result) =
  String.concat " -> " (List.map show_shape (arguments @ [ result ]))

let rec contains_error type_ =
  match Types.repr type_ with
  | Error -> true
  | App (left, right) | Arrow (left, right) ->
      contains_error left || contains_error right
  | Tuple types -> List.exists contains_error types
  | Var _ | Con _ | Rigid _ -> false

let check ~(types : (string, Globals.data) Hashtbl.t) env trust
    (signature : signature) (symbol : name) type_ =
  let name = signature.value.subject.value in
  let exception Invalid in
  let reject span message =
    Resolve.report env span message;
    raise Invalid
  in
  let flat = function
    | Types.Con "Prelude.Int" -> Some Int
    | Con "Prelude.Float" -> Some Float
    | Con "Prelude.Bool" -> Some Bool
    | Con "Prelude.Text" -> Some Text
    | Con "Bytes.Bytes" -> Some Bytes
    | Con "()" -> Some Unit
    | _ -> None
  in
  let element type_ =
    match flat type_ with Some Unit -> None | shape -> shape
  in
  let product name fields =
    let flat_fields =
      List.filter_map
        (fun (field, type_) ->
          Option.map (fun shape -> (field, shape)) (element type_))
        fields
    in
    if
      fields <> []
      && List.length fields <= 0xffff
      && List.length flat_fields = List.length fields
    then Some (Product { name; fields = flat_fields })
    else None
  in
  let record = function
    | Types.Con name
      when env.module_.origin = Private
           && Globals.module_of name = env.module_.name -> (
        match Hashtbl.find_opt types name with
        | Some { parameters = []; definition = Record fields; _ } ->
            product (Some name)
              (List.map (fun (field, t) -> ("f_" ^ field, t)) fields)
        | _ -> None)
    | _ -> None
  in
  let payload type_ =
    match record type_ with Some _ as shape -> shape | None -> element type_
  in
  let private_sum = function
    | Types.Con name
      when env.module_.origin = Private
           && Globals.module_of name = env.module_.name -> (
        match Hashtbl.find_opt types name with
        | Some { parameters = []; definition = Sum variants; _ } ->
            let field = function
              | [] -> Some None
              | [ type_ ] -> Option.map Option.some (payload type_)
              | _ -> None
            in
            let cases =
              List.filter_map
                (fun (case, fields) ->
                  Option.map (fun field -> (case, field)) (field fields))
                variants
            in
            if
              List.length cases <= 256
              && List.length cases = List.length variants
            then Some (Sum { name; cases })
            else None
        | _ -> None)
    | _ -> None
  in
  let output = function
    | Types.App (Con "Prelude.List", item) ->
        let shape =
          match private_sum item with
          | Some _ as sum -> sum
          | None -> payload item
        in
        Option.map (fun shape -> Vector shape) shape
    | Tuple items ->
        product None (List.mapi (fun i t -> ("f" ^ string_of_int i, t)) items)
    | Con "()" -> Some Unit
    | type_ -> payload type_
  in
  let input = function
    | Types.App (Con "Prelude.List", Con "Prelude.Text")
      when trust <> Trusted_pure ->
        Some (Vector Text)
    | type_ -> flat type_
  in
  let shape position span type_ =
    let invalid other =
      let reason =
        match other with
        | Types.Arrow _ -> "functions cannot cross the C boundary"
        | _ -> "this type cannot cross the C boundary"
      in
      reject span
        (sprintf "foreign %s of %s has type %s: %s" position name
           (Types.show other) reason)
    in
    let result = position = "result" in
    match ((if result then output else input) type_, type_) with
    | Some shape, _ -> shape
    | None, App (App (Con "Prelude.Result", ok), error) when result -> (
        match (output ok, private_sum error) with
        | Some ok, Some error -> Result (ok, error)
        | _ -> invalid type_)
    | None, App (Con "Prelude.Maybe", inner) when result -> (
        match flat inner with
        | Some ((Int | Text | Bytes) as inner) -> Maybe inner
        | _ -> invalid type_)
    | None, other when result -> (
        match private_sum other with Some sum -> sum | None -> invalid other)
    | None, other -> invalid other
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
      | Trusted_pure -> env.module_.name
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
