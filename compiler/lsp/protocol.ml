open Position

exception Invalid_params of string

(* What lstat, then stat, say of a path. A write changes the change time even
   when it keeps the size and the modification time, a rename over the file
   changes its inode, and a retargeted link changes what lstat says. *)
type stamp = file option * file option

and file = {
  device : int;
  inode : int;
  size : int;
  modified : float;
  changed : float;
}

(* An analysis with what it read: the package root of the document, and every
   module path it looked up, found or missing, as its canonical key and as
   spelled, with the stamp of the spelled path. *)
type checked = {
  result : (Program.result, string) result;
  root : string option;
  inputs : (string * string * stamp) list;
}

type document = {
  uri : string;
  path : string;
  source : source;
  mutable analysis : checked option;
}

type state = {
  output : out_channel;
  documents : (string, document) Hashtbl.t;
  (* The packages of each manifest directory, with the stamps of its voxi.pkg
     and voxi.lock when they were resolved. *)
  packages :
    ( string,
      (stamp * stamp) * (string -> (string * string) list, string) result )
    Hashtbl.t;
  published : (string, Json.t) Hashtbl.t;
  mutable initialized : bool;
  mutable shut_down : bool;
}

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
      (Loader.canonical document.path, document) :: buffers)
    state.documents []

let uri_of_path state path =
  let path = Loader.canonical path in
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
