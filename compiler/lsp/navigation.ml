(* Definition of written type names, constructors of patterns and local
   binders, and references of resolved values. A name is matched by what the resolver bound
   it to, never by its spelling. *)

open Position
open Protocol
open Features

type written =
  | Written_type of string list
  | Written_constructor of string list
  | Binder

(* A local binding of the current file, by the span that binds it, or a
   top-level member of a module, by the real path of that module. *)
type symbol =
  | Local of Span.t
  | Global of { path : string; member : string; module_ : Interface.module_ }

let rec pattern_names (pattern : Ast.pattern) =
  match pattern.value with
  | Constructor_pattern (path, arguments) ->
      (path.span, Written_constructor path.value)
      :: List.concat_map pattern_names arguments
  | Variable_pattern _ -> [ (pattern.span, Binder) ]
  | Tuple_pattern patterns -> List.concat_map pattern_names patterns
  | List_pattern (patterns, tail) ->
      List.concat_map pattern_names (patterns @ Option.to_list tail)
  | Wildcard | Int_pattern _ | Text_pattern _ | Unit_pattern -> []

(* The constructors and variables of patterns, the names of local equations
   and the capabilities of handlers. *)
let rec expression_names (expression : Ast.expression) =
  let patterns = List.concat_map pattern_names in
  let all = List.concat_map expression_names in
  match expression.value with
  | Variable _ | Constructor _ | Int _ | Float _ | Field_function _ | Unit -> []
  | Text parts ->
      List.concat_map
        (function
          | Ast.Literal _ -> [] | Interpolation part -> expression_names part)
        parts
  | Tuple items -> all items
  | List_literal (items, tail) -> all (items @ Option.to_list tail)
  | Access (target, _) | Try target | Not target -> expression_names target
  | Application (callee, arguments) -> all (callee :: arguments)
  | Binary (_, left, right) -> all [ left; right ]
  | Update (target, updates) -> all (target :: List.map snd updates)
  | When (subject, cases) ->
      expression_names subject
      @ List.concat_map
          (fun (pattern, body) -> patterns [ pattern ] @ expression_names body)
          cases
  | If (condition, then_, else_) -> all [ condition; then_; else_ ]
  | Lambda (parameters, body) -> patterns parameters @ expression_names body
  | Handler (capability, equations) ->
      (capability.span, Written_type capability.value)
      :: List.concat_map equation_names equations
  | Block statements ->
      List.concat_map
        (fun (statement : Ast.statement) ->
          match statement.value with
          | With handlers -> all handlers
          | Binding (pattern, value) ->
              patterns [ pattern ] @ expression_names value
          | Local_equation equation ->
              (equation.value.name.span, Binder) :: equation_names equation
          | Expression value -> expression_names value)
        statements

and equation_names (equation : Ast.equation) =
  List.concat_map pattern_names equation.value.parameters
  @ expression_names equation.value.body

let declaration_names (declaration : Ast.declaration) =
  match declaration.value with
  | Equation equation -> equation_names equation
  | Class { methods; _ } ->
      List.concat_map
        (fun (_, defaults) -> List.concat_map equation_names defaults)
        methods
  | Instance { equations; _ } -> List.concat_map equation_names equations
  | Test { body; _ } -> expression_names body
  | Type _ | Capability _ | Signature _ -> []

let file_names (file : Ast.file) =
  List.concat_map declaration_names file.declarations

let written_at (root : Resolve.env) offset =
  let file = root.module_.file in
  match
    List.find_map (type_name_at offset)
      (List.concat_map written_types file.declarations)
  with
  | Some (names, span) -> Some (span, Written_type names)
  | None ->
      List.find_opt (fun (span, _) -> contains span offset) (file_names file)

let constructor_module result (env : Resolve.env) names =
  let owner =
    match names with
    | [ name ] -> Resolve.owner_of env (fun i -> i.constructors) name
    | _ -> (
        match
          Resolve.lookup_member env (Interface.init names)
            (Interface.last names)
        with
        | Found (Member owner) -> Some owner
        | Found (Operation _) | Missing | Ambiguous | Unchecked -> None)
  in
  Option.bind owner (module_named result)

(* A standard module has no file an editor can open, so it has no location. *)
let location state (module_ : Interface.module_) span =
  if module_.origin <> User then None
  else
    Some
      (Json.Object
         [
           ("uri", String (uri_of_path state module_.path));
           ("range", range (source_of module_.source) span);
         ])

let written_declaration state result (root : Resolve.env) (span, written) =
  match written with
  | Written_type names -> (
      match Resolve.lookup_type root names with
      | Found { id; span; _ } ->
          Option.bind
            (module_named result (Program.module_of id))
            (fun (env : Resolve.env) -> location state env.module_ span)
      | Missing | Ambiguous | Unchecked -> None)
  | Written_constructor names ->
      Option.bind (constructor_module result root names)
        (fun (env : Resolve.env) ->
          Option.bind
            (declaration_of env.module_.file (Interface.last names))
            (fun (span, _) -> location state env.module_ span))
  | Binder -> location state root.module_ span

let definition state params =
  match Features.definition state params with
  | Json.Null -> (
      match text_document_position state params with
      | None -> Json.Null
      | Some (_, result, root, _, offset) -> (
          let at offset =
            Option.bind (written_at root offset)
              (written_declaration state result root)
          in
          match at offset with
          | Some found -> found
          | None -> Option.value (at (offset - 1)) ~default:Json.Null))
  | found -> found

let global result (module_name, member) =
  Option.map
    (fun (env : Resolve.env) ->
      Global
        {
          path = Loader.canonical env.module_.path;
          member;
          module_ = env.module_;
        })
    (module_named result module_name)

let variant_at (file : Ast.file) offset =
  List.find_map
    (fun (declaration : Ast.declaration) ->
      match declaration.value with
      | Type { definition = Variants variants; _ } ->
          List.find_map
            (fun ((variant : Ast.name), _) ->
              if contains variant.span offset then Some variant.value else None)
            variants
      | _ -> None)
    file.declarations

let symbol_at result (root : Resolve.env) typed offset =
  let own member = global result (root.module_.name, member) in
  let local_uses = !(root.module_.local_uses) in
  let finders =
    [
      (fun offset ->
        match expression_at typed offset with
        | Some { kind = Local _; span; _ } ->
            Option.map
              (fun binding -> Local binding)
              (List.assoc_opt span local_uses)
        | Some expression -> Option.bind (target expression) (global result)
        | None -> None);
      (fun offset -> Option.bind (declared_in root.module_.file offset) own);
      (fun offset -> Option.bind (variant_at root.module_.file offset) own);
      (fun offset ->
        match written_at root offset with
        | Some (_, Written_constructor names) ->
            Option.bind (constructor_module result root names)
              (fun (env : Resolve.env) ->
                global result (env.module_.name, Interface.last names))
        | Some (_, (Written_type _ | Binder)) | None -> None);
      (fun offset ->
        List.find_map
          (function
            | span, Binder when contains span offset -> Some (Local span)
            | _ -> None)
          (file_names root.module_.file));
    ]
  in
  let at offset = List.find_map (fun find -> find offset) finders in
  match at offset with None -> at (offset - 1) | found -> found

(* A qualified use [Module.member] is referred to by its last name. *)
let member_span source ({ start; stop } : Span.t) member =
  let length = String.length member in
  let member_start = stop - length in
  if member_start >= start && String.sub source member_start length = member
  then { Span.start = member_start; stop }
  else { start; stop }

let rec expressions (expression : Typed.expression) =
  expression :: List.concat_map expressions (children expression)

(* The uses of [path]'s [member] in the module a file declares. *)
let uses_of_member result (root : Resolve.env) (typed : Typed.module_) path
    member =
  let declares (env : Resolve.env) = Loader.canonical env.module_.path = path in
  let is_member module_name name =
    name = member
    && Option.fold ~none:false ~some:declares (module_named result module_name)
  in
  let source = root.module_.source in
  let in_expressions =
    List.filter_map
      (fun expression ->
        match target expression with
        | Some (module_name, name) when is_member module_name name ->
            Some (member_span source expression.span member)
        | _ -> None)
      (List.concat_map
         (fun declaration ->
           List.concat_map expressions (declaration_bodies declaration))
         typed.declarations)
  in
  let in_patterns =
    List.filter_map
      (function
        | span, Written_constructor names
          when Interface.last names = member
               && Option.fold ~none:false ~some:declares
                    (constructor_module result root names) ->
            Some (member_span source span member)
        | _ -> None)
      (file_names root.module_.file)
  in
  in_expressions @ in_patterns

(* The open documents, then the sources of the package of [document] that are
   not open, read from disk. *)
let searched state (document : document) =
  let buffers = open_buffers state in
  let on_disk =
    match Package.root document.path with
    | None -> []
    | Some root ->
        List.filter_map
          (fun path ->
            if List.mem_assoc (Loader.canonical path) buffers then None
            else
              match In_channel.with_open_bin path In_channel.input_all with
              | text ->
                  Some
                    {
                      uri = uri_of_path state path;
                      path;
                      source = source_of text;
                      analysis = None;
                    }
              | exception Sys_error _ -> None)
          (Package.sources root)
  in
  List.map snd buffers @ on_disk

(* shortcut: checks every file of the package that is not open on each
   request; cache those analyses by file stamp if large packages get slow. *)
let references state params =
  match text_document_position state params with
  | None -> Json.Null
  | Some (document, result, root, typed, offset) -> (
      let include_declaration =
        match Json.member "context" params with
        | Some context ->
            Json.member "includeDeclaration" context = Some (Bool true)
        | None -> false
      in
      let found =
        match symbol_at result root typed offset with
        | None -> None
        | Some (Local binding) ->
            let uses =
              List.filter_map
                (fun (use, bound) -> if bound = binding then Some use else None)
                !(root.module_.local_uses)
            in
            let declaration = if include_declaration then [ binding ] else [] in
            Some
              (List.map
                 (fun span -> (document.uri, document.source, span))
                 (declaration @ uses))
        | Some (Global { path; member; module_ }) ->
            let uses (document : document) =
              match analysis state document with
              | Ok ({ envs = root :: _; modules = typed :: _; _ } as result) ->
                  List.map
                    (fun span -> (document.uri, document.source, span))
                    (uses_of_member result root typed path member)
              | Ok _ | Error _ -> []
            in
            let declaration =
              match declaration_of module_.file member with
              | Some (span, _) when include_declaration && module_.origin = User
                ->
                  [
                    ( uri_of_path state module_.path,
                      source_of module_.source,
                      span );
                  ]
              | _ -> []
            in
            Some (declaration @ List.concat_map uses (searched state document))
      in
      match found with
      | None -> Json.Null
      | Some found ->
          let key (uri, _, ({ start; stop } : Span.t)) = (uri, start, stop) in
          Json.List
            (List.map
               (fun (uri, source, span) ->
                 Json.Object
                   [ ("uri", String uri); ("range", range source span) ])
               (List.sort_uniq
                  (fun left right -> compare (key left) (key right))
                  found)))
