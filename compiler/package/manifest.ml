type source = Path of string | Git of { url : string; ref_ : string }
type requirement = { package : string; source : source; span : Span.t }

type manifest = {
  name : string;
  path : string;
  text : string;
  requires : requirement list;
}

type locked = { package : string; url : string; ref_ : string; commit : string }

exception Failed of string

let fail message = raise (Failed message)
let manifest_file = "voxi.pkg"
let lock_file = "voxi.lock"

let read path =
  try In_channel.with_open_bin path In_channel.input_all
  with Sys_error message -> fail message

let at path text (span : Span.t) message =
  let line, column = Span.line_and_column text span.start in
  fail (Printf.sprintf "%s:%d:%d: %s" path line column message)

let std_prefixes =
  List.map
    (fun (name, _) -> List.hd (String.split_on_char '.' name))
    Std_modules.modules

let check_package_name name =
  match Lexer.tokenize ~path:"" name with
  | { tokens = [ (Token.Upper upper, _); (Eof, _) ]; errors = []; _ }
    when upper = name ->
      if List.mem name std_prefixes then fail (name ^ " is a standard module")
  | _ ->
      fail
        (Printf.sprintf
           "%S is not a package name: it starts with an upper-case letter and \
            holds only letters, digits and _"
           name)

let file_urls_allowed () = Sys.getenv_opt "VOXI_ALLOW_FILE_URLS" = Some "1"

(* No whitespace, quotes, ; $ ` or control characters: a URL is copied into
   voxi.lock and error messages, and must never read as shell text. *)
let valid_url url =
  (String.starts_with ~prefix:"https://" url
  || (file_urls_allowed () && String.starts_with ~prefix:"file://" url))
  && String.for_all
       (function
         | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' -> true
         | '-' | '.' | '_' | '~' | ':' | '/' | '@' | '%' | '+' -> true
         | _ -> false)
       url

let rec contains_dot_dot text =
  String.length text >= 2
  && (String.sub text 0 2 = ".."
     || contains_dot_dot (String.sub text 1 (String.length text - 1)))

let valid_ref ref_ =
  ref_ <> ""
  && ref_.[0] <> '-'
  && (not (contains_dot_dot ref_))
  && String.for_all
       (function
         | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '.' | '_' | '/' | '-' -> true
         | _ -> false)
       ref_

(* A manifest is read with the Voxi lexer, one statement per line:

     package Shop
     require Json path "../json"
     require Http git "https://example.com/http.git" "v1.2.0" *)
let parse_manifest path =
  (match Unix.lstat path with
  | { st_kind = S_REG; _ } -> ()
  | _ -> fail (path ^ " is not a regular file")
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> ());
  let text = read path in
  let { Lexer.tokens; errors; _ } = Lexer.tokenize ~path text in
  let at = at path text in
  List.iter (fun { Diagnostic.span; message; _ } -> at span message) errors;
  let literal (token, span) =
    match token with
    | Token.Text content
      when not (String.contains content '\\' || String.contains content '{') ->
        content
    | _ -> at span "expected a text without escapes or interpolation"
  in
  let name = ref None and requires = ref [] in
  let package_name (token, span) =
    match token with
    | Token.Upper name when List.mem name std_prefixes ->
        at span (name ^ " is a standard module")
    | Upper name -> name
    | _ -> at span "expected a package name"
  in
  let statement = function
    | [] -> ()
    | [ (Token.Lower "package", _); package ] when !name = None ->
        name := Some (package_name package)
    | (Lower "require", _) :: ((_, span) as package) :: rest ->
        let package = package_name package in
        if List.exists (fun (r : requirement) -> r.package = package) !requires
        then at span ("duplicate require " ^ package);
        let source =
          match rest with
          | [ (Lower "path", _); directory ] ->
              let directory_span = snd directory in
              let directory = literal directory in
              if directory = "" || not (Filename.is_relative directory) then
                at directory_span "a package path must be relative";
              Path directory
          | [ (Lower "git", _); url; ref_ ] ->
              let url_span = snd url and ref_span = snd ref_ in
              let url = literal url and ref_ = literal ref_ in
              if not (valid_url url) then
                at url_span
                  "a git URL starts with https:// and holds only letters, \
                   digits and - . _ ~ : / @ % +";
              if not (valid_ref ref_) then
                at ref_span
                  "a git ref is letters, digits, . _ / and -, without .. or a \
                   leading -";
              Git { url; ref_ }
          | _ -> at span "expected path \"DIR\" or git \"URL\" \"REF\""
        in
        requires := ({ package; source; span } : requirement) :: !requires
    | (_, span) :: _ -> at span "expected package or require"
  in
  let rec lines current = function
    | [] -> statement (List.rev current)
    | ((Token.Newline | Eof), _) :: rest ->
        statement (List.rev current);
        lines [] rest
    | token :: rest -> lines (token :: current) rest
  in
  lines [] tokens;
  match !name with
  | None -> fail (path ^ ": missing package line")
  | Some name -> { name; path; text; requires = List.rev !requires }

let is_hex length text =
  String.length text = length
  && String.for_all
       (function '0' .. '9' | 'a' .. 'f' -> true | _ -> false)
       text

let is_commit = is_hex 40

let words line =
  String.split_on_char ' ' (String.trim line) |> List.filter (( <> ) "")

let kind path =
  try Some (Unix.lstat path).st_kind
  with Unix.Unix_error (Unix.ENOENT, _, _) -> None

let parse_lock path =
  match kind path with
  | None -> []
  | Some Unix.S_REG ->
      List.fold_left
        (fun entries (index, line) ->
          match words line with
          | [] -> entries
          | [ package; url; ref_; commit ] when is_commit commit ->
              if List.exists (fun (e : locked) -> e.package = package) entries
              then
                fail
                  (Printf.sprintf "%s:%d: second line for %s" path index package);
              { package; url; ref_; commit } :: entries
          | _ -> fail (Printf.sprintf "%s:%d: cannot read line" path index))
        []
        (List.mapi
           (fun index line -> (index + 1, line))
           (String.split_on_char '\n' (read path)))
  | Some _ -> fail (path ^ " is not a regular file")
