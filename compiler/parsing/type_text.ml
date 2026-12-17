open Ast

let parenthesize_below min level text =
  if level < min then "(" ^ text ^ ")" else text

let rec type_text min (type_ : type_) =
  let text, level =
    match type_.value with
    | Type_name path -> (String.concat "." path, 2)
    | Type_variable name -> (name, 2)
    | Unit_type -> ("()", 2)
    | Tuple_type types ->
        ("(" ^ String.concat ", " (List.map (type_text 0) types) ^ ")", 2)
    | Type_application (head, arguments) ->
        (String.concat " " (List.map (type_text 2) (head :: arguments)), 1)
    | Function_type (argument, result) ->
        (type_text 1 argument ^ " -> " ^ type_text 0 result, 0)
  in
  parenthesize_below min level text
