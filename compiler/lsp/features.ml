open Position
open Protocol

let stamp path : stamp =
  let file stat =
    match stat path with
    | ({ st_dev; st_ino; st_size; st_mtime; st_ctime; _ } : Unix.stats) ->
        Some
          {
            device = st_dev;
            inode = st_ino;
            size = st_size;
            modified = st_mtime;
            changed = st_ctime;
          }
    | exception Unix.Unix_error _ -> None
  in
  (file Unix.lstat, file Unix.stat)

let manifest_stamps directory =
  ( stamp (Filename.concat directory Package.manifest_file),
    stamp (Filename.concat directory Package.lock_file) )

(* Resolving packages may run git, so it is done again only when the manifest
   or the lock of the directory change. *)
let packages state = function
  | None -> Ok (fun _ -> [])
  | Some directory -> (
      let stamps = manifest_stamps directory in
      match Hashtbl.find_opt state.packages directory with
      | Some (seen, packages) when seen = stamps -> packages
      | _ ->
          let packages = Package.packages directory in
          Hashtbl.replace state.packages directory (stamps, packages);
          packages)

(* Checks [text] as the contents of [document], reading the other open
   documents from their buffers. The loader asks [buffer] for every module path
   it looks up, transitively and whether or not a file is there, so those paths
   are all the files the result depends on. *)
let check_inputs state document text =
  let buffers = open_buffers state in
  let looked_up = ref [] in
  let buffer path =
    let key = Loader.canonical path in
    looked_up := (key, path) :: !looked_up;
    Option.map (fun other -> other.source.text) (List.assoc_opt key buffers)
  in
  let root = Package.root document.path in
  let result =
    match packages state root with
    | Error message -> Error message
    | Ok packages -> (
        try Ok (Program.program ~packages ~buffer ?root document.path text)
        with error ->
          Error ("internal error while checking: " ^ Printexc.to_string error))
  in
  let inputs =
    List.map
      (fun (key, path) -> (key, path, stamp path))
      (List.sort_uniq compare !looked_up)
  in
  { result; root; inputs }

let check state document text = (check_inputs state document text).result

let analysis state document =
  match document.analysis with
  | Some checked -> checked.result
  | None ->
      let checked = check_inputs state document document.source.text in
      document.analysis <- Some checked;
      checked.result

(* [location related] is the LSP location of a related span, which may lie in
   another file than [source]. *)
let diagnostic ~location source ({ span; message; related } : Diagnostic.t) =
  let related_information =
    match related with
    | [] -> []
    | related ->
        [
          ( "relatedInformation",
            Json.List
              (List.map
                 (fun (related : Diagnostic.related) ->
                   Json.Object
                     [
                       ("location", location related);
                       ("message", String related.message);
                     ])
                 related) );
        ]
  in
  Json.Object
    ([
       ("range", range source span);
       ("severity", Int 1);
       ("source", String "sari");
       ("message", String message);
     ]
    @ related_information)

(* A standard module has no file an editor can open, so a note into one goes
   into the message instead of a related location. *)
let fold_std_notes (envs : Resolve.env list) (error : Diagnostic.t) =
  let std_module (related : Diagnostic.related) =
    List.find_opt
      (fun (env : Resolve.env) ->
        env.module_.origin <> User && env.module_.path = related.path)
      envs
  in
  let std, related =
    List.partition (fun note -> Option.is_some (std_module note)) error.related
  in
  let message =
    List.fold_left
      (fun message (note : Diagnostic.related) ->
        Printf.sprintf "%s (%s in the standard module %s)" message note.message
          (Option.get (std_module note)).module_.name)
      error.message std
  in
  { error with message; related }

let diagnostics state document =
  Json.List
    (match analysis state document with
    | Ok { files = (_, _, errors) :: _ as files; envs; _ } ->
        let location (related : Diagnostic.related) =
          let source =
            match
              List.find_opt (fun (path, _, _) -> path = related.path) files
            with
            | Some (_, text, _) -> source_of text
            | None -> source_of ""
          in
          Json.Object
            [
              ("uri", String (uri_of_path state related.path));
              ("range", range source related.span);
            ]
        in
        List.map
          (fun error ->
            diagnostic ~location document.source (fold_std_notes envs error))
          errors
    | Ok { files = []; _ } -> []
    | Error message ->
        [
          diagnostic
            ~location:(fun _ -> Json.Null)
            document.source
            (Diagnostic.make { start = 0; stop = 0 } message);
        ])

let publish state document =
  let diagnostics = diagnostics state document in
  Hashtbl.replace state.published document.uri diagnostics;
  notify state "textDocument/publishDiagnostics"
    (Object [ ("uri", String document.uri); ("diagnostics", diagnostics) ])

(* With SARI_LSP_DEBUG set, each refresh lists on standard error the documents
   it rechecked, then checks every open document afresh and reports those whose
   published diagnostics differ. *)
let debug = Sys.getenv_opt "SARI_LSP_DEBUG" <> None

let report_stale state documents =
  List.iter
    (fun document ->
      let fresh = diagnostics state { document with analysis = None } in
      if Hashtbl.find_opt state.published document.uri <> Some fresh then
        Printf.eprintf "sari lsp: stale diagnostics for %s\n%!" document.uri)
    documents

(* Whether [document] now belongs to another package than when it was checked,
   or the manifest or lock of its package changed since they were resolved. *)
let package_changed state document =
  let root = Package.root document.path in
  (match document.analysis with
    | Some checked -> checked.root <> root
    | None -> false)
  ||
  match root with
  | None -> false
  | Some directory -> (
      match Hashtbl.find_opt state.packages directory with
      | Some (seen, _) -> seen <> manifest_stamps directory
      | None -> false)

(* Rechecks the open documents whose analysis may be out of date after the
   buffer of [changed] was opened, edited or closed: those not checked yet,
   those that looked up [changed], and those that read a file whose stamp
   changed on disk, such as a missing import that now exists. A change to a
   manifest or a lock, or a document now in another package than when it was
   last checked, [changed] included by its [previous] check, rechecks them
   all. *)
let refresh ?changed ?previous state =
  let moved =
    match (changed, previous) with
    | Some path, Some previous -> previous.root <> Package.root path
    | _ -> false
  in
  let changed = Option.map Loader.canonical changed in
  let documents =
    List.sort
      (fun left right -> compare left.uri right.uri)
      (List.of_seq (Hashtbl.to_seq_values state.documents))
  in
  let full = moved || List.exists (package_changed state) documents in
  let out_of_date document =
    match document.analysis with
    | None -> true
    | Some { inputs; _ } ->
        full
        || List.exists
             (fun (key, path, seen) -> Some key = changed || stamp path <> seen)
             inputs
  in
  let rechecked = List.filter out_of_date documents in
  List.iter (fun document -> document.analysis <- None) rechecked;
  Timings.measure_each "refresh"
    (Printf.sprintf "rechecked %d of %d documents" (List.length rechecked)
       (List.length documents))
    (fun () -> List.iter (publish state) rechecked);
  if debug then begin
    Printf.eprintf "sari lsp: rechecked %d of %d:%s\n%!" (List.length rechecked)
      (List.length documents)
      (String.concat ""
         (List.map (fun document -> " " ^ document.uri) rechecked));
    report_stale state documents
  end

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
  | Tuple items -> items
  | List (items, tail) -> items @ Option.to_list tail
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

let name_of (expression : Typed.expression) =
  match expression.kind with
  | Local name | Method { name; _ } | Operation { name; _ } -> Some name
  | Global { name; _ } | Constructor { name; _ } -> Some (Types.short name)
  | _ -> None

let is_name expression = Option.is_some (name_of expression)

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

let documentation (result : Program.result) (module_name, member) =
  Option.bind (module_named result module_name) (fun (env : Resolve.env) ->
      Docs.describe env.module_ member)

(* Whether the type at a use is the declared one with its variables renamed,
   each to a distinct variable. *)
let as_declared (declared : Ast.type_) type_ =
  let renamed = ref [] in
  let same_variable (left : Types.t) (right : Types.t) =
    match (left, right) with
    | Var left, Var right -> left == right
    | Rigid left, Rigid right -> left = right
    | _ -> false
  in
  let rec same (declared : Ast.type_) type_ =
    match (declared.value, Types.repr type_) with
    | Type_variable name, ((Var _ | Rigid _) as found) -> (
        match List.assoc_opt name !renamed with
        | Some earlier -> same_variable earlier found
        | None ->
            let taken =
              List.exists (fun (_, other) -> same_variable other found) !renamed
            in
            (not taken)
            &&
            (renamed := (name, found) :: !renamed;
             true))
    | Type_variable _, _ -> false
    | Type_application (head, arguments), found ->
        let found_head, found_arguments = Types.spine found in
        same head found_head
        && List.length arguments = List.length found_arguments
        && List.for_all2 same arguments found_arguments
    | Function_type (argument, result), Arrow (found_argument, found_result) ->
        same argument found_argument && same result found_result
    | Tuple_type items, Tuple found ->
        List.length items = List.length found && List.for_all2 same items found
    | (Type_name _ | Unit_type), _ -> true
    | (Function_type _ | Tuple_type _), _ -> false
  in
  same declared type_

(* The documentation of a name at a use, and below it the type at this use when
   it is not the declared one: [fold] on a list of Int adds
   [-- here: (Int -> Int -> Int) -> Int -> List Int -> Int]. *)
let use_documentation result (module_name, member) type_ =
  let declared =
    Option.bind (module_named result module_name) (fun (env : Resolve.env) ->
        declaration_of env.module_.file member)
  in
  let here =
    match declared with
    | Some (_, Some (signature : Ast.signature))
      when not
             (Types.erroneous type_
             || as_declared signature.value.signature_type type_) ->
        "\n-- here: " ^ Types.show type_
    | _ -> ""
  in
  Option.map
    (fun text -> text ^ here)
    (documentation result (module_name, member))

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

let typed name type_ = name ^ " : " ^ Types.show type_

(* An expression that only holds others, such as a block, has no hover, since
   its type belongs to the whole expression. The caller handles a caret just
   after a name. A global, method or operation shows its documentation, any
   other name its type at this use. *)
let expression_hover result module_ offset =
  Option.bind (innermost module_ offset) (fun (expression : Typed.expression) ->
      let answer text = Some (text, Some expression.span) in
      let documented =
        match expression.kind with
        | Global _ | Method _ | Operation _ ->
            Option.bind (target expression) (fun found ->
                use_documentation result found expression.type_)
        | _ -> None
      in
      match (documented, name_of expression, expression.kind) with
      | Some text, _, _ -> answer text
      | None, Some name, _ -> answer (typed name expression.type_)
      | None, None, Field (target, name) when offset >= target.span.stop ->
          answer (typed name expression.type_)
      | None, None, Field_function name ->
          answer (typed ("." ^ name) expression.type_)
      | None, None, (Int _ | Float _ | Text _ | Unit) ->
          answer (Types.show expression.type_)
      | None, None, _ -> None)

let name_hover (module_ : Typed.module_) offset =
  List.find_map
    (fun (span, name, type_) ->
      if contains span offset then Some (typed name type_, Some span) else None)
    module_.names

(* The name a declaration head declares, if any, and where the head ends. *)
let head (declaration : Ast.declaration) =
  match declaration.value with
  | Type { name; _ } | Capability { name; _ } -> Some (Some name, name.span.stop)
  | Class { name; parameter; _ } -> Some (Some name, parameter.span.stop)
  | Instance { instance_type; _ } -> Some (None, instance_type.span.stop)
  | Signature _ | Equation _ | Test _ -> None

let slice (env : Resolve.env) start stop =
  String.sub env.module_.source start (stop - start)

(* A named head shows the documentation of its name, an instance its head. *)
let declaration_head (env : Resolve.env) offset =
  List.find_map
    (fun (declaration : Ast.declaration) ->
      match head declaration with
      | Some (name, head_stop)
        when declaration.span.start <= offset && offset < head_stop -> (
          match name with
          | Some name ->
              Option.map
                (fun text -> (text, None))
                (Docs.describe env.module_ name.value)
          | None ->
              let start = declaration.span.start in
              Some
                (String.sub env.module_.source start (head_stop - start), None))
      | _ -> None)
    env.module_.file.declarations

let rec type_name_at offset (type_ : Ast.type_) =
  if not (contains type_.span offset) then None
  else
    match type_.value with
    | Type_name names -> Some (names, type_.span)
    | Type_application (head, arguments) ->
        List.find_map (type_name_at offset) (head :: arguments)
    | Function_type (argument, result) ->
        List.find_map (type_name_at offset) [ argument; result ]
    | Tuple_type types -> List.find_map (type_name_at offset) types
    | Type_variable _ | Unit_type -> None

let written_types (declaration : Ast.declaration) =
  let signature (signature : Ast.signature) =
    signature.value.signature_type :: signature.value.context
  in
  match declaration.value with
  | Signature found -> signature found
  | Type { definition = Variants variants; _ } -> List.concat_map snd variants
  | Type { definition = Fields fields; _ } -> List.map snd fields
  | Capability { operations; _ } -> List.concat_map signature operations
  | Class { methods; _ } ->
      List.concat_map (fun (found, _) -> signature found) methods
  | Instance { class_name; instance_type; _ } ->
      [
        { value = Type_name class_name.value; span = class_name.span };
        instance_type;
      ]
  | Type { definition = Primitive; _ } | Equation _ | Test _ -> []

let type_hover (result : Program.result) (root : Resolve.env) offset =
  let declared id =
    documentation result (Program.module_of id, Types.short id)
  in
  Option.bind
    (List.find_map (type_name_at offset)
       (List.concat_map written_types root.module_.file.declarations))
    (fun (names, span) ->
      match Resolve.lookup_type root names with
      | Found { id; _ } ->
          Option.map (fun text -> (text, Some span)) (declared id)
      | Missing | Ambiguous | Unchecked -> None)

let module_hover (root : Resolve.env) offset =
  List.find_map
    (fun ({ module_name; alias } : Ast.import) ->
      let spans =
        module_name.span
        :: Option.to_list
             (Option.map (fun (name : Ast.name) -> name.span) alias)
      in
      List.find_map
        (fun span ->
          if contains span offset then
            Some ("module " ^ Ast.dotted module_name.value, Some span)
          else None)
        spans)
    root.module_.file.imports

let signature_hover result (root : Resolve.env) offset =
  Option.bind (declared_at root.module_.file offset) (fun member ->
      Option.map
        (fun text -> (text, None))
        (documentation result (root.module_.name, member)))

let hover state params =
  match text_document_position state params with
  | None -> Json.Null
  | Some (document, result, root, typed, offset) -> (
      let at offset =
        List.find_map
          (fun find -> find offset)
          [
            expression_hover result typed;
            signature_hover result root;
            name_hover typed;
            type_hover result root;
            declaration_head root;
            module_hover root;
          ]
      in
      let found =
        match at offset with None -> at (offset - 1) | found -> found
      in
      match found with
      | None -> Json.Null
      | Some (text, span) ->
          let contents =
            ( "contents",
              Json.Object
                [
                  ("kind", String "markdown");
                  ("value", String ("```sari\n" ^ text ^ "\n```"));
                ] )
          in
          let range =
            Option.to_list
              (Option.map
                 (fun span -> ("range", range document.source span))
                 span)
          in
          Json.Object (contents :: range))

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
          | Some ((env : Resolve.env), member) when env.module_.origin = User
            -> (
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
      match Formatter.format ~path:document.path text with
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
