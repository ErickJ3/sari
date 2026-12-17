(* A Language Server Protocol server over stdio: JSON-RPC messages framed by a
   Content-Length header, documents synchronized in full, positions in UTF-16
   code units. *)

exception Invalid_params of string

type source = { text : string; starts : int array }

type document = {
  uri : string;
  path : string;
  source : source;
  mutable analysis : (Program.result, string) result option;
}

type stamp = (float * int) option

type state = {
  output : out_channel;
  documents : (string, document) Hashtbl.t;
  (* The packages of each manifest directory, with the stamps of its voxi.pkg
     and voxi.lock when they were resolved. *)
  packages :
    ( string,
      (stamp * stamp) * (string -> (string * string) list, string) result )
    Hashtbl.t;
  mutable initialized : bool;
  mutable shut_down : bool;
}

let source_of text =
  let starts = ref [ 0 ] in
  String.iteri
    (fun index c -> if c = '\n' then starts := (index + 1) :: !starts)
    text;
  { text; starts = Array.of_list (List.rev !starts) }

let utf8_width lead =
  if lead < 0x80 then 1
  else if lead < 0xE0 then 2
  else if lead < 0xF0 then 3
  else 4

(* A code point beyond the Basic Multilingual Plane takes two UTF-16 units. *)
let utf16_width lead = if lead >= 0xF0 then 2 else 1

let position { text; starts } offset =
  let offset = max 0 (min offset (String.length text)) in
  let rec line_of low high =
    if low >= high then low
    else
      let middle = (low + high + 1) / 2 in
      if starts.(middle) <= offset then line_of middle high
      else line_of low (middle - 1)
  in
  let line = line_of 0 (Array.length starts - 1) in
  let units = ref 0 in
  for index = starts.(line) to offset - 1 do
    let code = Char.code text.[index] in
    if code land 0xC0 <> 0x80 then units := !units + utf16_width code
  done;
  Json.Object [ ("line", Int line); ("character", Int !units) ]

let offset { text; starts } ~line ~character =
  let length = String.length text in
  if line >= Array.length starts then length
  else
    let rec walk index units =
      if units >= character || index >= length || text.[index] = '\n' then index
      else
        let code = Char.code text.[index] in
        walk (min length (index + utf8_width code)) (units + utf16_width code)
    in
    walk starts.(line) 0

let range source ({ start; stop } : Span.t) =
  Json.Object
    [ ("start", position source start); ("end", position source stop) ]

let hex_value c =
  match c with
  | '0' .. '9' -> Some (Char.code c - Char.code '0')
  | 'a' .. 'f' -> Some (Char.code c - Char.code 'a' + 10)
  | 'A' .. 'F' -> Some (Char.code c - Char.code 'A' + 10)
  | _ -> None

let path_of_uri uri =
  let scheme = "file://" in
  let prefix = String.length scheme in
  if not (String.starts_with ~prefix:scheme uri) then
    raise (Invalid_params ("not a file URI: " ^ uri));
  let buffer = Buffer.create (String.length uri) in
  let rec decode index =
    if index < String.length uri then
      match uri.[index] with
      | '%' when index + 2 < String.length uri -> (
          match (hex_value uri.[index + 1], hex_value uri.[index + 2]) with
          | Some high, Some low ->
              Buffer.add_char buffer (Char.chr ((high * 16) + low));
              decode (index + 3)
          | _ -> raise (Invalid_params ("bad escape in URI: " ^ uri)))
      | c ->
          Buffer.add_char buffer c;
          decode (index + 1)
  in
  decode prefix;
  Buffer.contents buffer

let open_buffers state =
  Hashtbl.fold
    (fun _ document buffers ->
      (Resolve.canonical document.path, document) :: buffers)
    state.documents []

let uri_of_path state path =
  let path = Resolve.canonical path in
  match
    Option.map
      (fun document -> document.uri)
      (List.assoc_opt path (open_buffers state))
  with
  | Some uri -> uri
  | None ->
      let buffer = Buffer.create (String.length path + 8) in
      Buffer.add_string buffer "file://";
      String.iter
        (fun c ->
          match c with
          | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '/' | '-' | '.' | '_' | '~'
            ->
              Buffer.add_char buffer c
          | c ->
              Buffer.add_string buffer (Printf.sprintf "%%%02X" (Char.code c)))
        path;
      Buffer.contents buffer

let send state message =
  let body = Json.to_string message in
  Printf.fprintf state.output "Content-Length: %d\r\n\r\n%s"
    (String.length body) body;
  flush state.output

let respond state id result =
  send state
    (Object [ ("jsonrpc", String "2.0"); ("id", id); ("result", result) ])

let respond_error state id code message =
  send state
    (Object
       [
         ("jsonrpc", String "2.0");
         ("id", id);
         ("error", Object [ ("code", Int code); ("message", String message) ]);
       ])

let notify state method_ params =
  send state
    (Object
       [
         ("jsonrpc", String "2.0");
         ("method", String method_);
         ("params", params);
       ])

let parse_error = -32700
let invalid_request = -32600
let method_not_found = -32601
let invalid_params = -32602
let internal_error = -32603
let server_not_initialized = -32002

let field key json =
  match Json.member key json with
  | Some value -> value
  | None -> raise (Invalid_params ("missing field " ^ key))

let string_field key json =
  match field key json with
  | String value -> value
  | _ -> raise (Invalid_params (key ^ " is not a string"))

let natural_field key json =
  match field key json with
  | Int value when value >= 0 -> value
  | _ -> raise (Invalid_params (key ^ " is not a natural number"))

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
          (List.assoc_opt (Resolve.canonical path) buffers)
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

let capabilities =
  Json.Object
    [
      ( "capabilities",
        Object
          [
            ("positionEncoding", String "utf-16");
            ( "textDocumentSync",
              Object [ ("openClose", Bool true); ("change", Int 1) ] );
            ("hoverProvider", Bool true);
            ("definitionProvider", Bool true);
            ("documentFormattingProvider", Bool true);
          ] );
      ("serverInfo", Object [ ("name", String "voxi") ]);
    ]

exception Method_not_found

let request state method_ params =
  match method_ with
  | "initialize" ->
      state.initialized <- true;
      capabilities
  | "shutdown" ->
      state.shut_down <- true;
      Null
  | "textDocument/hover" -> hover state params
  | "textDocument/definition" -> definition state params
  | "textDocument/formatting" -> formatting state params
  | _ -> raise Method_not_found

let open_document state params =
  let item = field "textDocument" params in
  let uri = string_field "uri" item in
  Hashtbl.replace state.documents uri
    {
      uri;
      path = path_of_uri uri;
      source = source_of (string_field "text" item);
      analysis = None;
    };
  refresh state

let change_document state params =
  let uri = string_field "uri" (field "textDocument" params) in
  let text =
    match field "contentChanges" params with
    | List (_ :: _ as changes) ->
        string_field "text" (List.nth changes (List.length changes - 1))
    | _ -> raise (Invalid_params "contentChanges is not a non-empty list")
  in
  match Hashtbl.find_opt state.documents uri with
  | Some document ->
      Hashtbl.replace state.documents uri
        { document with source = source_of text; analysis = None };
      refresh state
  | None -> raise (Invalid_params ("document is not open: " ^ uri))

let close_document state params =
  let uri = string_field "uri" (field "textDocument" params) in
  Hashtbl.remove state.documents uri;
  notify state "textDocument/publishDiagnostics"
    (Object [ ("uri", String uri); ("diagnostics", List []) ]);
  refresh state

let notification state method_ params =
  match method_ with
  | "textDocument/didOpen" -> open_document state params
  | "textDocument/didChange" -> change_document state params
  | "textDocument/didClose" -> close_document state params
  | _ -> ()

(* [Some code] when the server must exit with [code]. *)
let handle state message =
  match message with
  | Error error ->
      respond_error state Null parse_error error;
      None
  | Ok message -> (
      let params =
        Option.value ~default:Json.Null (Json.member "params" message)
      in
      match (Json.member "method" message, Json.member "id" message) with
      | Some (String "exit"), None -> Some (if state.shut_down then 0 else 1)
      | Some (String method_), None ->
          (if state.initialized && not state.shut_down then
             try notification state method_ params with
             | Invalid_params message ->
                 Printf.eprintf "voxi lsp: %s: %s\n%!" method_ message
             | error ->
                 Printf.eprintf "voxi lsp: %s: %s\n%!" method_
                   (Printexc.to_string error));
          None
      | Some (String method_), Some ((Int _ | String _) as id) ->
          (match
             if (not state.initialized) && method_ <> "initialize" then
               Error (server_not_initialized, "the server is not initialized")
             else if state.shut_down then
               Error (invalid_request, "the server is shut down")
             else
               try Ok (request state method_ params) with
               | Invalid_params message -> Error (invalid_params, message)
               | Method_not_found ->
                   Error (method_not_found, "unknown method " ^ method_)
               | error -> Error (internal_error, Printexc.to_string error)
           with
          | Ok result -> respond state id result
          | Error (code, text) -> respond_error state id code text);
          None
      | None, Some _
        when Json.member "method" message = None
             && (Json.member "result" message <> None
                || Json.member "error" message <> None) ->
          None
      | _ ->
          let id =
            match Json.member "id" message with
            | Some ((Int _ | String _) as id) -> id
            | _ -> Null
          in
          respond_error state id invalid_request "not a request or notification";
          None)

type frame = Eof | Body of string | Bad_header of string

let max_length = 64 * 1024 * 1024

type length = Missing | Length of int | Bad of string

let content_length value =
  let digits = String.for_all (fun c -> c >= '0' && c <= '9') value in
  if value = "" || not digits then Bad ("invalid Content-Length " ^ value)
  else if String.length value > 9 || int_of_string value > max_length then
    Bad "message larger than 64 MiB"
  else Length (int_of_string value)

let read_frame ?first input =
  let strip line =
    if String.ends_with ~suffix:"\r" line then
      String.sub line 0 (String.length line - 1)
    else line
  in
  let next () = Option.map strip (In_channel.input_line input) in
  let rec headers length seen = function
    | None -> Eof
    | Some "" when not seen -> headers length false (next ())
    | Some "" -> (
        match length with
        | Length length -> (
            match really_input_string input length with
            | body -> Body body
            | exception End_of_file -> Eof)
        | Missing -> Bad_header "missing Content-Length header"
        | Bad reason -> Bad_header reason)
    | Some line -> (
        match String.index_opt line ':' with
        | Some colon
          when String.lowercase_ascii (String.trim (String.sub line 0 colon))
               = "content-length" ->
            let value =
              String.sub line (colon + 1) (String.length line - colon - 1)
            in
            headers (content_length (String.trim value)) true (next ())
        | _ -> headers length true (next ()))
  in
  headers Missing false
    (match first with Some line -> Some (strip line) | None -> next ())

(* After a header without a usable length the body cannot be skipped, so
   reading resumes at the next "Content-Length:", which yields the rest of its
   line. *)
let resynchronize input =
  let marker = "Content-Length:" in
  let rec scan matched =
    if matched = String.length marker then
      Option.map (fun rest -> marker ^ rest) (In_channel.input_line input)
    else
      match In_channel.input_char input with
      | None -> None
      | Some c when c = marker.[matched] -> scan (matched + 1)
      | Some c when c = marker.[0] -> scan 1
      | Some _ -> scan 0
  in
  scan 0

(* The exit code: 0 after shutdown then exit, 1 otherwise. *)
let serve input output =
  let state =
    {
      output;
      documents = Hashtbl.create 8;
      packages = Hashtbl.create 4;
      initialized = false;
      shut_down = false;
    }
  in
  let rec loop ?first () =
    match read_frame ?first input with
    | Eof -> if state.shut_down then 0 else 1
    | Bad_header error -> (
        respond_error state Null parse_error error;
        match resynchronize input with
        | Some first -> loop ~first ()
        | None -> if state.shut_down then 0 else 1)
    | Body body -> (
        let message =
          match Json.parse body with
          | message -> Ok message
          | exception Json.Malformed error -> Error error
        in
        match handle state message with Some code -> code | None -> loop ())
  in
  loop ()
