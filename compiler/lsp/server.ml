(* A Language Server Protocol server over stdio: JSON-RPC messages framed by a
   Content-Length header, documents synchronized in full, positions in UTF-16
   code units. *)

open Position
open Protocol
open Features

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
            ("referencesProvider", Bool true);
            ( "completionProvider",
              Object [ ("triggerCharacters", List [ String "." ]) ] );
            ("documentFormattingProvider", Bool true);
          ] );
      ("serverInfo", Object [ ("name", String "sari") ]);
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
  | "textDocument/definition" -> Navigation.definition state params
  | "textDocument/references" -> Navigation.references state params
  | "textDocument/formatting" -> formatting state params
  | "textDocument/completion" -> Completion.completion state params
  | _ -> raise Method_not_found

let open_document state params =
  let item = field "textDocument" params in
  let uri = string_field "uri" item in
  let path = path_of_uri uri in
  let previous =
    Option.bind (Hashtbl.find_opt state.documents uri) (fun document ->
        document.analysis)
  in
  Hashtbl.replace state.documents uri
    {
      uri;
      path;
      source = source_of (string_field "text" item);
      analysis = None;
    };
  refresh ~changed:path ?previous state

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
      refresh ~changed:document.path ?previous:document.analysis state
  | None -> raise (Invalid_params ("document is not open: " ^ uri))

let close_document state params =
  let uri = string_field "uri" (field "textDocument" params) in
  let closed = Hashtbl.find_opt state.documents uri in
  Hashtbl.remove state.documents uri;
  Hashtbl.remove state.published uri;
  notify state "textDocument/publishDiagnostics"
    (Object [ ("uri", String uri); ("diagnostics", List []) ]);
  refresh ?changed:(Option.map (fun document -> document.path) closed) state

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
                 Printf.eprintf "sari lsp: %s: %s\n%!" method_ message
             | error ->
                 Printf.eprintf "sari lsp: %s: %s\n%!" method_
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
      published = Hashtbl.create 8;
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
