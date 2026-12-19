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
  let tuple items =
    let fields =
      List.mapi (fun i t -> ("f" ^ string_of_int i, element t)) items
    in
    if items <> [] && List.for_all (fun (_, shape) -> shape <> None) fields then
      Ok
        (Product
           {
             name = None;
             fields = List.map (fun (f, s) -> (f, Option.get s)) fields;
           })
    else Error None
  in
  (* A private type is checked once per direction, so a type shared by many
     fields costs no more than one used once. An error is the path to the
     field that cannot cross, empty when the type itself cannot. A type met
     again while it is being checked is part of a cycle. *)
  let checked = Hashtbl.create 16 in
  let rec private_shape ~input type_ =
    match type_ with
    | Types.Con name
      when env.module_.origin = Private
           && Globals.module_of name = env.module_.name
           && not (String.contains (Types.short name) '_') -> (
        match Hashtbl.find_opt checked (input, name) with
        | Some (Some result) -> result
        | Some None -> Error []
        | None ->
            Hashtbl.replace checked (input, name) None;
            let result = private_definition ~input name in
            Hashtbl.replace checked (input, name) (Some result);
            result)
    | _ -> Error []
  and private_definition ~input name =
    let field type_ =
      match type_ with
      | Types.App (Con "Prelude.List", Con "Prelude.Text") when input ->
          Ok (Vector Text)
      | App (Con "Prelude.Maybe", inner) when input -> (
          match flat inner with
          | Some ((Int | Text | Bytes) as inner) -> Ok (Maybe inner)
          | _ -> Error [])
      | _ -> (
          match element type_ with
          | Some shape -> Ok shape
          | None -> private_shape ~input type_)
    in
    let each check items =
      List.fold_left
        (fun checked (label, item) ->
          Result.bind checked (fun done_ ->
              match check item with
              | Ok shape -> Ok ((label, shape) :: done_)
              | Error path -> Error (label :: path)))
        (Ok []) items
      |> Result.map List.rev
    in
    match Hashtbl.find_opt types name with
    | Some { parameters = []; definition = Record fields; _ }
      when fields <> [] && List.length fields <= 0xffff ->
        each field fields
        |> Result.map (fun fields ->
            Product
              {
                name = Some name;
                fields = List.map (fun (f, shape) -> ("f_" ^ f, shape)) fields;
              })
    | Some { parameters = []; definition = Sum variants; _ }
      when List.length variants <= 256 ->
        let case = function
          | [] -> Ok None
          | [ type_ ] -> (
              match field type_ with
              | Ok (Sum _ | Maybe _ | Vector _) -> Error []
              | payload -> Result.map Option.some payload)
          | _ -> Error []
        in
        each case variants |> Result.map (fun cases -> Sum { name; cases })
    | _ -> Error []
  in
  let private_type ~input type_ =
    Result.map_error
      (function
        | [] -> None
        | path ->
            let part =
              match type_ with
              | Types.Con name -> (
                  match Hashtbl.find_opt types name with
                  | Some { definition = Sum _; _ } -> "case"
                  | _ -> "field")
              | _ -> "field"
            in
            Some
              (sprintf "%s %s of %s" part (String.concat "." path)
                 (Types.show type_)))
      (private_shape ~input type_)
  in
  let private_sum type_ =
    match private_type ~input:false type_ with
    | Ok (Sum _) as sum -> sum
    | Ok _ -> Error None
    | Error _ as error -> error
  in
  let payload type_ =
    match element type_ with
    | Some shape -> Ok shape
    | None -> (
        match private_type ~input:false type_ with
        | Ok (Product _) as record -> record
        | Ok _ -> Error None
        | Error _ as error -> error)
  in
  let output = function
    | Types.App (Con "Prelude.List", item) -> (
        match element item with
        | Some shape -> Ok (Vector shape)
        | None ->
            Result.map
              (fun shape -> Vector shape)
              (private_type ~input:false item))
    | Tuple items -> tuple items
    | Con "()" -> Ok Unit
    | type_ -> payload type_
  in
  let input = function
    | Types.App (Con "Prelude.List", Con "Prelude.Text")
      when trust <> Trusted_pure ->
        Ok (Vector Text)
    | type_ -> (
        match flat type_ with
        | Some shape -> Ok shape
        | None when trust = Trusted_pure -> Error None
        | None -> (
            match private_type ~input:true type_ with
            | Ok (Product _) as record -> record
            | Ok _ -> Error None
            | Error _ as error -> error))
  in
  let shape position span type_ =
    let invalid detail other =
      let reason =
        match (detail, other) with
        | Some field, _ -> field ^ " cannot cross the C boundary"
        | None, Types.Arrow _ -> "functions cannot cross the C boundary"
        | None, _ -> "this type cannot cross the C boundary"
      in
      reject span
        (sprintf "foreign %s of %s has type %s: %s" position name
           (Types.show other) reason)
    in
    let result = position = "result" in
    match ((if result then output else input) type_, type_) with
    | Ok shape, _ -> shape
    | Error _, App (App (Con "Prelude.Result", ok), error) when result -> (
        match (output ok, private_sum error) with
        | Ok ok, Ok error -> Result (ok, error)
        | Error detail, _ | _, Error detail -> invalid detail type_)
    | Error detail, App (Con "Prelude.Maybe", inner) when result -> (
        match flat inner with
        | Some ((Int | Text | Bytes) as inner) -> Maybe inner
        | _ -> invalid detail type_)
    | Error detail, other when result -> (
        match private_sum other with
        | Ok sum -> sum
        | Error _ -> invalid detail other)
    | Error detail, other -> invalid detail other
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
