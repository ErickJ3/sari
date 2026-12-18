open Ast
open Parse_state

let starts_type_atom state =
  match peek state with
  | Token.Upper _ | Lower _ | Symbol "(" -> true
  | _ -> false

let rec type_ state = function_tail state (type_application state)

and function_tail state argument =
  if peek state = Token.Symbol "->" then (
    advance state;
    let result = type_ state in
    {
      value = Function_type (argument, result);
      span = join argument.span result.span;
    })
  else argument

and type_application state =
  match peek state with
  | Token.Upper _ | Lower _ ->
      let start = start state in
      let head = type_atom state in
      let arguments = type_atoms state in
      if arguments = [] then head
      else finish state start (Type_application (head, arguments))
  | _ -> type_atom state

and type_atoms state =
  if starts_type_atom state then
    let atom = type_atom state in
    atom :: type_atoms state
  else []

and type_atom state =
  match peek state with
  | Token.Upper _ ->
      let path = path state "a type" in
      { value = Type_name path.value; span = path.span }
  | Lower name ->
      let span = current_span state in
      advance state;
      { value = Type_variable name; span }
  | Symbol "(" ->
      parenthesized state type_ ~unit:Unit_type ~tuple:(fun types ->
          Tuple_type types)
  | _ -> fail_expected state "a type"

let signature state =
  let start = start state in
  let subject = lower state "a name" in
  expect state (Token.Symbol ":") "':'";
  let constraint_ state =
    match peek state with
    | Token.Upper _ -> type_application state
    | _ -> fail_expected state "a constraint"
  in
  let context, signature_type =
    match peek state with
    | Token.Upper _ -> (
        let constraints = separated state constraint_ "," in
        match (peek state, constraints) with
        | Symbol "=>", _ ->
            advance state;
            (constraints, type_ state)
        | _, [ argument ] -> ([], function_tail state argument)
        | _ -> fail_expected state "'=>' after the context")
    | _ -> ([], type_ state)
  in
  finish state start { subject; context; signature_type; symbol = None }
