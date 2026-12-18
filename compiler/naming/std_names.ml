open Ast

let is_upper name = Lexer.is_upper name.[0]

let reserved_alias std_names { module_name; alias } =
  match alias with
  | None -> None
  | Some alias when module_name.value = [ alias.value ] -> None
  | Some alias -> (
      let prefix = alias.value ^ "." in
      let matches name =
        name = alias.value || String.starts_with ~prefix name
      in
      match List.sort String.compare (List.filter matches std_names) with
      | [] -> None
      | name :: _ -> Some name)

let rec qualifiers_of (expression : expression) =
  match expression.value with
  | Constructor name -> Some [ name ]
  | Access (target, member) when is_upper member.value ->
      Option.map (fun names -> names @ [ member.value ]) (qualifiers_of target)
  | _ -> None

let type_level_names (file : file) =
  List.filter_map
    (fun (declaration : declaration) ->
      match declaration.value with
      | Type { name; _ } | Capability { name; _ } | Class { name; _ } ->
          Some name.value
      | _ -> None)
    file.declarations

(* The candidates mirror the lookups of [Resolve]: a qualified value or
   constructor takes the longest module prefix of its qualifiers, and a type
   name [P.M] may be the type M of module P or the type named like module P.M
   itself. A bare name never reaches a standard module, except a type named like
   its module ([Net], [Dict]) that the Prelude does not declare. No name whose
   first component the file declares itself reaches a standard module. *)
let named ~is_std ~prelude_types (file : file) =
  let explicit =
    List.filter_map
      (fun { module_name; alias } ->
        let name = dotted module_name.value in
        match alias with
        | Some alias when alias.value <> name -> None
        | _ -> Some name)
      file.imports
  in
  let local = type_level_names file in
  let found = ref [] in
  let add names span =
    let name = dotted names in
    if
      is_std name
      && (not (List.mem (List.hd names) local))
      && (not (List.mem name explicit))
      && not (List.mem_assoc name !found)
    then found := (name, { value = names; span }) :: !found
  in
  let rec longest qualifiers span =
    match qualifiers with
    | [] -> ()
    | _ when is_std (dotted qualifiers) -> add qualifiers span
    | _ -> longest (Interface.init qualifiers) span
  in
  let type_name names span =
    match names with
    | [ name ] -> if not (List.mem name prelude_types) then add names span
    | _ ->
        add names span;
        add (Interface.init names) span
  in
  let rec type_ (node : type_) =
    match node.value with
    | Type_name names -> type_name names node.span
    | Type_variable _ | Unit_type -> ()
    | Type_application (head, arguments) -> List.iter type_ (head :: arguments)
    | Function_type (argument, result) ->
        type_ argument;
        type_ result
    | Tuple_type types -> List.iter type_ types
  in
  let signature (signature : signature) =
    List.iter type_ signature.value.context;
    type_ signature.value.signature_type
  in
  let rec pattern (node : pattern) =
    match node.value with
    | Constructor_pattern (names, arguments) ->
        if List.length names.value > 1 then
          longest (Interface.init names.value) names.span;
        List.iter pattern arguments
    | Tuple_pattern patterns -> List.iter pattern patterns
    | List_pattern (patterns, tail) ->
        List.iter pattern (patterns @ Option.to_list tail)
    | Wildcard | Variable_pattern _ | Int_pattern _ | Text_pattern _
    | Unit_pattern ->
        ()
  in
  let rec expression (node : expression) =
    match node.value with
    | Variable _ | Constructor _ | Int _ | Float _ | Unit | Field_function _ ->
        ()
    | Text parts ->
        List.iter
          (function Literal _ -> () | Interpolation part -> expression part)
          parts
    | Tuple items -> List.iter expression items
    | List_literal (items, tail) ->
        List.iter expression (items @ Option.to_list tail)
    | Access (target, _) -> (
        match qualifiers_of target with
        | Some qualifiers -> longest qualifiers node.span
        | None -> expression target)
    | Application (callee, arguments) ->
        List.iter expression (callee :: arguments)
    | Try operand | Not operand -> expression operand
    | Binary (_, left, right) ->
        expression left;
        expression right
    | Update (target, updates) ->
        expression target;
        List.iter (fun (_, value) -> expression value) updates
    | When (subject, branches) ->
        expression subject;
        List.iter
          (fun (case, body) ->
            pattern case;
            expression body)
          branches
    | If (condition, then_branch, else_branch) ->
        List.iter expression [ condition; then_branch; else_branch ]
    | Lambda (parameters, body) ->
        List.iter pattern parameters;
        expression body
    | Handler (names, equations) ->
        type_name names.value names.span;
        List.iter equation equations
    | Block statements -> List.iter statement statements
  and equation (node : equation) =
    List.iter pattern node.value.parameters;
    expression node.value.body
  and statement (node : statement) =
    match node.value with
    | With handlers -> List.iter expression handlers
    | Binding (bound, value) ->
        pattern bound;
        expression value
    | Local_equation local -> equation local
    | Expression value -> expression value
  in
  let declaration (node : declaration) =
    match node.value with
    | Type { definition = Variants variants; _ } ->
        List.iter (fun (_, arguments) -> List.iter type_ arguments) variants
    | Type { definition = Fields fields; _ } ->
        List.iter (fun (_, field) -> type_ field) fields
    | Type { definition = Primitive; _ } -> ()
    | Capability { operations; _ } -> List.iter signature operations
    | Class { methods; _ } ->
        List.iter
          (fun (method_, defaults) ->
            signature method_;
            List.iter equation defaults)
          methods
    | Instance { class_name; instance_type; equations } ->
        type_name class_name.value class_name.span;
        type_ instance_type;
        List.iter equation equations
    | Signature method_ -> signature method_
    | Equation method_ -> equation method_
    | Test { body; _ } -> expression body
  in
  List.iter declaration file.declarations;
  List.rev_map snd !found
