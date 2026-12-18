(* textDocument/completion. A buffer being typed rarely parses at the caret:
   "Text." leaves a dangling dot. When no word touches the caret, a
   placeholder name is inserted there, so the copy reads "Text.placeholder",
   and the copy is checked like the buffer; the parser recovers at the next
   declaration from any other error. The text before the caret picks the
   group:

     tot|            Scope: local bindings, then the module's own names
     Json.Read.pa|   Members ["Json"; "Read"]: what that module exports
     report.st|      Fields: the fields of the record type of report *)

open Position
open Protocol
open Features

(* A name the document does not contain, so no binding can share it. *)
let placeholder text =
  let rec free name =
    let length = String.length name in
    let rec taken index =
      index + length <= String.length text
      && (String.sub text index length = name || taken (index + 1))
    in
    if taken 0 then free (name ^ "_") else name
  in
  free "sari_completion"

let is_word c =
  match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false

let rec back_while keep text index =
  if index > 0 && keep text.[index - 1] then back_while keep text (index - 1)
  else index

type group = Scope | Members of string list | Fields

let group text start =
  if start = 0 || text.[start - 1] <> '.' then Scope
  else
    let dot = start - 1 in
    let from = back_while (fun c -> is_word c || c = '.') text dot in
    let path = String.split_on_char '.' (String.sub text from (dot - from)) in
    if List.for_all (fun name -> name <> "" && Resolve.is_upper name) path then
      Members path
    else Fields

let function_kind = 3
let constructor_kind = 4
let field_kind = 5
let variable_kind = 6
let module_kind = 9

let type_kind : Interface.kind -> int = function
  | Type_kind -> 22
  | Capability_kind -> 8
  | Class_kind -> 7

let value_kind type_ =
  match Types.repr type_ with Arrow _ -> function_kind | _ -> variable_kind

let item ?detail label kind =
  ( label,
    Json.Object
      ([ ("label", Json.String label); ("kind", Int kind) ]
      @ Option.to_list
          (Option.map (fun text -> ("detail", Json.String text)) detail)) )

let rec pattern_names (pattern : Ast.pattern) =
  match pattern.value with
  | Variable_pattern name -> [ (name, pattern.span) ]
  | Constructor_pattern (_, patterns) | Tuple_pattern patterns ->
      List.concat_map pattern_names patterns
  | List_pattern (patterns, tail) ->
      List.concat_map pattern_names (patterns @ Option.to_list tail)
  | Wildcard | Int_pattern _ | Text_pattern _ | Unit_pattern -> []

(* The local bindings visible at [offset], innermost first, as the resolver
   scopes them. *)
let rec visible offset (expression : Ast.expression) =
  let deeper = List.concat_map (visible offset) in
  if not (contains expression.span offset) then []
  else
    match expression.value with
    | Variable _ | Constructor _ | Int _ | Float _ | Field_function _ | Unit ->
        []
    | Text parts ->
        deeper
          (List.filter_map
             (function
               | Ast.Interpolation part -> Some part | Literal _ -> None)
             parts)
    | Tuple items -> deeper items
    | List_literal (items, tail) -> deeper (items @ Option.to_list tail)
    | Access (target, _) | Try target | Not target -> deeper [ target ]
    | Application (callee, arguments) -> deeper (callee :: arguments)
    | Binary (_, left, right) -> deeper [ left; right ]
    | Update (target, updates) -> deeper (target :: List.map snd updates)
    | If (condition, then_, else_) -> deeper [ condition; then_; else_ ]
    | When (subject, branches) ->
        deeper [ subject ]
        @ List.concat_map
            (fun (pattern, body) -> scoped offset [ pattern ] body)
            branches
    | Lambda (parameters, body) -> scoped offset parameters body
    | Handler (_, equations) -> List.concat_map (equation offset) equations
    | Block statements -> block offset statements

and scoped offset patterns (body : Ast.expression) =
  if contains body.span offset then
    visible offset body @ List.concat_map pattern_names patterns
  else []

and equation offset (equation : Ast.equation) =
  scoped offset equation.value.parameters equation.value.body

and block offset statements =
  let rec go frame = function
    | [] -> []
    | (statement : Ast.statement) :: rest ->
        let name (found : Ast.equation) =
          (found.value.name.value, found.value.name.span)
        in
        let here =
          if contains statement.span offset then
            (match statement.value with
              | With handlers -> List.concat_map (visible offset) handlers
              | Binding (_, value) | Expression value -> visible offset value
              | Local_equation found -> equation offset found @ [ name found ])
            @ frame
          else []
        in
        let frame =
          match statement.value with
          | Binding (pattern, _) -> pattern_names pattern @ frame
          | Local_equation found -> name found :: frame
          | With _ | Expression _ -> frame
        in
        here @ go frame rest
  in
  go [] statements

let visible_at (file : Ast.file) offset =
  List.concat_map
    (fun (declaration : Ast.declaration) ->
      match declaration.value with
      | Equation found -> equation offset found
      | Class { methods; _ } ->
          List.concat_map
            (fun (_, defaults) -> List.concat_map (equation offset) defaults)
            methods
      | Instance { equations; _ } -> List.concat_map (equation offset) equations
      | Test { body; _ } -> visible offset body
      | Type _ | Capability _ | Signature _ -> [])
    file.declarations

let typed_module (result : Program.result) name =
  List.find_opt
    (fun (typed : Typed.module_) -> typed.name = name)
    result.modules

let type_at (typed : Typed.module_ option) span =
  Option.bind typed (fun (typed : Typed.module_) ->
      List.find_map
        (fun (found, _, type_) -> if found = span then Some type_ else None)
        typed.names)

let sorted_keys table =
  List.sort compare (List.of_seq (Hashtbl.to_seq_keys table))

let value_item result (env : Resolve.env) member =
  let id = env.module_.name ^ "." ^ member in
  let type_ =
    Option.bind (typed_module result env.module_.name)
      (fun (typed : Typed.module_) ->
        List.find_map
          (function
            | Typed.Function { name; type_; _ } when name = id -> Some type_
            | _ -> None)
          typed.declarations)
  in
  let detail =
    match signature_text result (env.module_.name, member) with
    | Some text -> Some text
    | None -> Option.map (typed member) type_
  in
  item ?detail member (Option.fold ~none:function_kind ~some:value_kind type_)

(* A record's constructor is named after its type and takes its fields in
   order. *)
let record_constructor typed (env : Resolve.env) name =
  List.find_map
    (fun (declaration : Ast.declaration) ->
      match declaration.value with
      | Type { name = found; parameters; definition = Fields fields }
        when found.value = name ->
          let types =
            List.filter_map
              (fun ((field : Ast.name), _) -> type_at typed field.span)
              fields
          in
          let result =
            Types.apply
              (Con (env.module_.name ^ "." ^ name))
              (List.map (fun (p : Ast.name) -> Types.Rigid p.value) parameters)
          in
          if List.length types = List.length fields then
            Some (List.fold_right (fun a r -> Types.Arrow (a, r)) types result)
          else None
      | _ -> None)
    env.module_.file.declarations

let constructor_item result (env : Resolve.env) name =
  let module_types = typed_module result env.module_.name in
  let type_ =
    match
      type_at module_types
        (Hashtbl.find env.module_.interface.constructors name)
    with
    | Some type_ -> Some type_
    | None -> record_constructor module_types env name
  in
  item ?detail:(Option.map (typed name) type_) name constructor_kind

let values result (env : Resolve.env) =
  List.map (value_item result env) (sorted_keys env.module_.interface.values)
  @ List.map
      (constructor_item result env)
      (sorted_keys env.module_.interface.constructors)

let scope_items result (root : Resolve.env) offset =
  let typed = typed_module result root.module_.name in
  List.map
    (fun (name, span) ->
      match type_at typed span with
      | Some type_ ->
          item ~detail:(Features.typed name type_) name (value_kind type_)
      | None -> item name variable_kind)
    (visible_at root.module_.file offset)
  @ values result root

(* The first line of a type's declaration, as hover shows it in full. *)
let type_item (env : Resolve.env) name =
  let detail =
    List.find_map
      (fun (declaration : Ast.declaration) ->
        match head declaration with
        | Some (Some found, head_stop) when found.value = name ->
            let stop =
              match declaration.value with
              | Type _ -> declaration.span.stop
              | _ -> head_stop
            in
            let text = slice env declaration.span.start stop in
            Some (List.hd (String.split_on_char '\n' text))
        | _ -> None)
      env.module_.file.declarations
  in
  item ?detail name
    (type_kind (Hashtbl.find env.module_.interface.types name).kind)

(* A path names what [use] gave it: an alias, a module in full, or a standard
   module the file reaches without a [use]. *)
let member_items result (root : Resolve.env) path =
  let name = Ast.dotted path in
  let import_name ({ module_name; alias } : Ast.import) =
    match alias with
    | Some alias -> alias.value
    | None -> Ast.dotted module_name.value
  in
  let imports =
    List.filter
      (fun (import, _) -> Std_names.reserved_alias root.std_names import = None)
      root.module_.imports
  in
  let target =
    List.find_map
      (fun (import, target) ->
        if import_name import = name then target else None)
      (imports @ root.module_.std_imports)
  in
  (* As in the resolver, a module-level declaration named like the first
     component of a standard module hides it; an alias does not. *)
  let reaches_std std =
    not
      (Hashtbl.mem root.module_.interface.types
         (List.hd (String.split_on_char '.' std)))
  in
  let prefix = name ^ "." in
  let submodules =
    List.sort_uniq compare
      (List.filter_map
         (fun full ->
           if String.starts_with ~prefix full then
             let rest =
               String.sub full (String.length prefix)
                 (String.length full - String.length prefix)
             in
             Some (List.hd (String.split_on_char '.' rest))
           else None)
         (List.filter reaches_std root.std_names
         @ List.map (fun (import, _) -> import_name import) imports))
  in
  List.map (fun submodule -> item submodule module_kind) submodules
  @
  match
    Option.bind target (fun (target : Interface.module_) ->
        module_named result target.name)
  with
  | Some env ->
      values result env
      @ List.map (type_item env) (sorted_keys env.module_.interface.types)
  | None -> []

let field_items result typed offset =
  match innermost typed offset with
  | Some { kind = Field (target, _); _ } -> (
      match Types.spine target.type_ with
      | Con id, _ -> (
          match module_named result (Program.module_of id) with
          | Some env ->
              List.concat_map
                (fun (declaration : Ast.declaration) ->
                  match declaration.value with
                  | Type { name; definition = Fields fields; _ }
                    when name.value = Types.short id ->
                      List.map
                        (fun ((field : Ast.name), (type_ : Ast.type_)) ->
                          item
                            ~detail:(slice env field.span.start type_.span.stop)
                            field.value field_kind)
                        fields
                  | _ -> [])
                env.module_.file.declarations
          | None -> [])
      | _ -> [])
  | _ -> []

(* An inner binding hides an outer one of the same name, and a local hides
   a top-level name, so each label is listed once, at its first place. *)
let distinct ~placeholder items =
  let seen = Hashtbl.create 16 in
  List.filter_map
    (fun (label, json) ->
      if label = placeholder || Hashtbl.mem seen label then None
      else (
        Hashtbl.add seen label ();
        Some json))
    items

let completion state params =
  let uri = string_field "uri" (field "textDocument" params) in
  let position = field "position" params in
  let line = natural_field "line" position in
  let character = natural_field "character" position in
  match Hashtbl.find_opt state.documents uri with
  | None -> Json.Null
  | Some document -> (
      let text = document.source.text in
      let offset = offset document.source ~line ~character in
      let start = back_while is_word text offset in
      let placeholder = placeholder text in
      let checked =
        let at_word =
          start < offset
          || (offset < String.length text && is_word text.[offset])
        in
        if at_word then text
        else
          String.sub text 0 offset ^ placeholder
          ^ String.sub text offset (String.length text - offset)
      in
      match check state document checked with
      | Ok ({ envs = root :: _; modules = typed :: _; _ } as result) ->
          Json.List
            (distinct ~placeholder
               (match group text start with
               | Scope -> scope_items result root start
               | Members path -> member_items result root path
               | Fields -> field_items result typed start))
      | _ -> Json.Null)
