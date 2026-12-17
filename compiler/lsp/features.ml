open Position
open Protocol

let stamp path : stamp =
  match Unix.stat path with
  | { st_mtime; st_size; _ } -> Some (st_mtime, st_size)
  | exception Unix.Unix_error _ -> None

(* Resolving packages may run git, so it is done again only when the manifest
   or the lock of the directory change. *)
let packages state directory =
  if not (Package.has_manifest directory) then Ok (fun _ -> [])
  else
    let stamps =
      ( stamp (Filename.concat directory Package.manifest_file),
        stamp (Filename.concat directory Package.lock_file) )
    in
    match Hashtbl.find_opt state.packages directory with
    | Some (seen, packages) when seen = stamps -> packages
    | _ ->
        let packages = Package.packages directory in
        Hashtbl.replace state.packages directory (stamps, packages);
        packages

let analysis state document =
  match document.analysis with
  | Some analysis -> analysis
  | None ->
      let buffers = open_buffers state in
      let buffer path =
        Option.map
          (fun other -> other.source.text)
          (List.assoc_opt (Loader.canonical path) buffers)
      in
      let analysis =
        match packages state (Filename.dirname document.path) with
        | Error message -> Error message
        | Ok packages -> (
            try
              Ok
                (Program.program ~packages ~buffer document.path
                   document.source.text)
            with error ->
              Error
                ("internal error while checking: " ^ Printexc.to_string error))
      in
      document.analysis <- Some analysis;
      analysis

let publish state document =
  let diagnostic span message =
    Json.Object
      [
        ("range", range document.source span);
        ("severity", Int 1);
        ("source", String "voxi");
        ("message", String message);
      ]
  in
  let diagnostics =
    match analysis state document with
    | Ok { files = (_, _, errors) :: _; _ } ->
        List.map (fun (span, message) -> diagnostic span message) errors
    | Ok { files = []; _ } -> []
    | Error message -> [ diagnostic { start = 0; stop = 0 } message ]
  in
  notify state "textDocument/publishDiagnostics"
    (Object [ ("uri", String document.uri); ("diagnostics", List diagnostics) ])

(* shortcut: rechecks every open document on each change, fine for the few
   files an editor keeps open; track imports to recheck only dependents if it
   gets slow. *)
let refresh state =
  let documents =
    List.sort
      (fun left right -> compare left.uri right.uri)
      (List.of_seq (Hashtbl.to_seq_values state.documents))
  in
  List.iter (fun document -> document.analysis <- None) documents;
  List.iter (publish state) documents

let children (expression : Typed.expression) =
  let bodies clauses =
    List.map (fun (clause : Typed.clause) -> clause.body) clauses
  in
  match expression.kind with
  | Local _ | Global _ | Method _ | Operation _ | Constructor _ | Int _
  | Float _ | Field_function _ | Unit | Invalid ->
      []
  | Text parts ->
      List.filter_map
        (function Typed.Part part -> Some part | Literal _ -> None)
        parts
  | Field (target, _) | Try target | Not target | Lambda (_, target) ->
      [ target ]
  | Update (target, updates) -> target :: List.map snd updates
  | Tuple items | List items -> items
  | Apply (callee, arguments) -> callee :: arguments
  | And (left, right)
  | Or (left, right)
  | Equal (left, right)
  | Not_equal (left, right)
  | Pipe (left, right)
  | Compose { left; right; _ } ->
      [ left; right ]
  | Compare { compare; left; right; _ } -> [ compare; left; right ]
  | If (condition, then_, else_) -> [ condition; then_; else_ ]
  | When (subject, cases) -> subject :: List.map snd cases
  | Handler { operations; _ } ->
      List.concat_map (fun (_, clauses) -> bodies clauses) operations
  | Block statements ->
      List.concat_map
        (function
          | Typed.With handlers -> handlers
          | Binding (_, value) | Expression value -> [ value ]
          | Local_function (_, clauses) -> bodies clauses)
        statements

let declaration_bodies : Typed.declaration -> Typed.expression list =
  let bodies clauses =
    List.map (fun (clause : Typed.clause) -> clause.body) clauses
  in
  function
  | Function { clauses; _ } -> bodies clauses
  | Class { defaults = methods; _ } | Instance { methods; _ } ->
      List.concat_map (fun (_, clauses) -> bodies clauses) methods
  | Test { body; _ } -> [ body ]
  | Type _ | Capability _ -> []

let contains ({ start; stop } : Span.t) offset =
  start <= offset && offset < stop

(* On equal spans the deeper expression wins, so a name beats the call that
   wraps it. *)
let innermost (module_ : Typed.module_) offset =
  let width (expression : Typed.expression) =
    expression.span.stop - expression.span.start
  in
  let rec visit best (expression : Typed.expression) =
    let best =
      match (expression.kind, best) with
      | Invalid, _ -> best
      | _ when not (contains expression.span offset) -> best
      | _, Some found when width found < width expression -> best
      | _ -> Some expression
    in
    List.fold_left visit best (children expression)
  in
  List.fold_left
    (fun best declaration ->
      List.fold_left visit best (declaration_bodies declaration))
    None module_.declarations

let is_name (expression : Typed.expression) =
  match expression.kind with
  | Local _ | Global _ | Method _ | Operation _ | Constructor _ -> true
  | _ -> false

(* A caret just after a name, as editors place it, still points at it. *)
let expression_at module_ offset =
  match innermost module_ offset with
  | Some found when is_name found -> Some found
  | found -> (
      match innermost module_ (offset - 1) with
      | Some before when is_name before -> Some before
      | _ -> found)

(* The span of the name that declares [member] in [file], and its signature
   when it has one. *)
let declaration_of (file : Ast.file) member =
  let signature (signature : Ast.signature) =
    if signature.value.subject.value = member then
      Some (signature.value.subject.span, Some signature)
    else None
  in
  let named (name : Ast.name) =
    if name.value = member then Some (name.span, None) else None
  in
  List.find_map
    (fun (declaration : Ast.declaration) ->
      match declaration.value with
      | Signature found -> signature found
      | Equation equation -> named equation.value.name
      | Type { definition = Variants variants; _ } ->
          List.find_map (fun (variant, _) -> named variant) variants
      | Type { name; definition = Fields _; _ } -> named name
      | Type { definition = Primitive; _ } -> None
      | Capability { operations; _ } -> List.find_map signature operations
      | Class { methods; _ } ->
          List.find_map (fun (found, _) -> signature found) methods
      | Instance _ | Test _ -> None)
    file.declarations

(* The member a top-level declaration at [offset] names. *)
let declared_in (file : Ast.file) offset =
  let name (name : Ast.name) =
    if contains name.span offset then Some name.value else None
  in
  let signature (signature : Ast.signature) = name signature.value.subject in
  List.find_map
    (fun (declaration : Ast.declaration) ->
      match declaration.value with
      | Signature found -> signature found
      | Equation equation -> name equation.value.name
      | Capability { operations; _ } -> List.find_map signature operations
      | Class { methods; _ } ->
          List.find_map (fun (found, _) -> signature found) methods
      | Type _ | Instance _ | Test _ -> None)
    file.declarations

let declared_at file offset =
  match declared_in file offset with
  | None -> declared_in file (offset - 1)
  | found -> found

(* The module and member a resolved name points to. *)
let target (expression : Typed.expression) =
  match expression.kind with
  | Global { name; _ } | Constructor { name; _ } ->
      Some (Program.module_of name, Types.short name)
  | Method { class_; name; _ } -> Some (Program.module_of class_, name)
  | Operation { capability; name } -> Some (Program.module_of capability, name)
  | _ -> None

let module_named (result : Program.result) name =
  List.find_opt (fun (env : Resolve.env) -> env.module_.name = name) result.envs

let signature_text (result : Program.result) (module_name, member) =
  Option.bind (module_named result module_name) (fun (env : Resolve.env) ->
      match declaration_of env.module_.file member with
      | Some (_, Some { span = { start; stop }; _ }) ->
          Some (String.sub env.module_.source start (stop - start))
      | _ -> None)

let text_document_position state params =
  let uri = string_field "uri" (field "textDocument" params) in
  let position = field "position" params in
  let line = natural_field "line" position in
  let character = natural_field "character" position in
  match Hashtbl.find_opt state.documents uri with
  | None -> None
  | Some document -> (
      match analysis state document with
      | Ok ({ envs = root :: _; modules = typed :: _; _ } as result) ->
          Some
            ( document,
              result,
              root,
              typed,
              offset document.source ~line ~character )
      | _ -> None)

let hover state params =
  let markdown text =
    Json.Object
      [
        ("kind", String "markdown");
        ("value", String ("```voxi\n" ^ text ^ "\n```"));
      ]
  in
  match text_document_position state params with
  | None -> Json.Null
  | Some (document, result, root, typed, offset) -> (
      let answer text span =
        Json.Object
          [ ("contents", markdown text); ("range", range document.source span) ]
      in
      let typed_of name (expression : Typed.expression) =
        name ^ " : " ^ Types.show expression.type_
      in
      match expression_at typed offset with
      | Some expression ->
          let text =
            match (expression.kind, target expression) with
            | Local name, _ -> typed_of name expression
            | Constructor { name; _ }, _ ->
                typed_of (Types.short name) expression
            | _, Some target -> (
                match signature_text result target with
                | Some text -> text
                | None -> typed_of (snd target) expression)
            | _ -> Types.show expression.type_
          in
          answer text expression.span
      | None -> (
          match declared_at root.module_.file offset with
          | Some member -> (
              match signature_text result (root.module_.name, member) with
              | Some text -> Json.Object [ ("contents", markdown text) ]
              | None -> Json.Null)
          | None -> Json.Null))

let definition state params =
  match text_document_position state params with
  | None -> Json.Null
  | Some (document, result, root, typed, offset) -> (
      let location uri source span =
        Json.Object [ ("uri", String uri); ("range", range source span) ]
      in
      match expression_at typed offset with
      | Some { kind = Local _; span; _ } -> (
          match List.assoc_opt span !(root.module_.local_uses) with
          | Some binding -> location document.uri document.source binding
          | None -> Json.Null)
      | Some expression -> (
          match
            Option.bind (target expression) (fun (name, member) ->
                Option.map (fun env -> (env, member)) (module_named result name))
          with
          | Some ((env : Resolve.env), member) when not env.module_.std -> (
              match declaration_of env.module_.file member with
              | Some (span, _) ->
                  location
                    (uri_of_path state env.module_.path)
                    (source_of env.module_.source)
                    span
              | None -> Json.Null)
          | _ -> Json.Null)
      | None -> Json.Null)

let formatting state params =
  let uri = string_field "uri" (field "textDocument" params) in
  match Hashtbl.find_opt state.documents uri with
  | None -> Json.Null
  | Some document -> (
      let { text; _ } = document.source in
      match Formatter.format text with
      | Ok formatted when formatted <> text ->
          List
            [
              Object
                [
                  ( "range",
                    Object
                      [
                        ("start", position document.source 0);
                        ("end", position document.source (String.length text));
                      ] );
                  ("newText", String formatted);
                ];
            ]
      | Ok _ | Error _ -> List [])
