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

let file_urls_allowed () = Sys.getenv_opt "VOXI_ALLOW_FILE_URLS" = Some "1"

let valid_url url =
  String.starts_with ~prefix:"https://" url
  || (file_urls_allowed () && String.starts_with ~prefix:"file://" url)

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
  let text = read path in
  let { Lexer.tokens; errors; _ } = Lexer.tokenize text in
  let at = at path text in
  List.iter (fun (span, message) -> at span message) errors;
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
                at url_span "a git URL must start with https://";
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

let is_commit text =
  String.length text = 40
  && String.for_all
       (function '0' .. '9' | 'a' .. 'f' -> true | _ -> false)
       text

let words line =
  String.split_on_char ' ' (String.trim line) |> List.filter (( <> ) "")

let parse_lock path =
  if not (Sys.file_exists path) then []
  else
    List.concat
      (List.mapi
         (fun index line ->
           match words line with
           | [] -> []
           | [ package; url; ref_; commit ] when is_commit commit ->
               [ { package; url; ref_; commit } ]
           | _ ->
               fail (Printf.sprintf "%s:%d: cannot read line" path (index + 1)))
         (String.split_on_char '\n' (read path)))

let cache () =
  match (Sys.getenv_opt "VOXI_CACHE", Sys.getenv_opt "XDG_CACHE_HOME") with
  | Some directory, _ when directory <> "" -> directory
  | _, Some directory when directory <> "" -> Filename.concat directory "voxi"
  | _ -> (
      match Sys.getenv_opt "HOME" with
      | Some home -> Filename.concat (Filename.concat home ".cache") "voxi"
      | None -> fail "cannot find a cache directory: set VOXI_CACHE")

let source_directory commit =
  Filename.concat (Filename.concat (cache ()) "src") commit

let rec make_directory path =
  if not (Sys.file_exists path) then begin
    make_directory (Filename.dirname path);
    Sys.mkdir path 0o755
  end

let git_environment () =
  Array.append
    (Array.of_list
       (List.filter
          (fun binding -> not (String.starts_with ~prefix:"GIT_" binding))
          (Array.to_list (Unix.environment ()))))
    [|
      "GIT_CONFIG_GLOBAL=/dev/null";
      "GIT_CONFIG_NOSYSTEM=1";
      "GIT_TERMINAL_PROMPT=0";
    |]

(* Fixed argv and no shell. No user configuration, hooks, symlinks, submodules
   or transport other than https, so fetching never runs a package's code. *)
let git arguments =
  let settings =
    [
      "core.hooksPath=/dev/null";
      "core.symlinks=false";
      "core.protectHFS=true";
      "core.protectNTFS=true";
      "submodule.recurse=false";
      "protocol.allow=never";
      "protocol.https.allow=always";
    ]
    @ if file_urls_allowed () then [ "protocol.file.allow=always" ] else []
  in
  let argv =
    Array.of_list
      (("git" :: List.concat_map (fun setting -> [ "-c"; setting ]) settings)
      @ arguments)
  in
  let output, input = Unix.pipe ~cloexec:true () in
  let process =
    Unix.create_process_env "git" argv (git_environment ()) Unix.stdin input
      Unix.stderr
  in
  Unix.close input;
  let channel = Unix.in_channel_of_descr output in
  let text = In_channel.input_all channel in
  In_channel.close channel;
  match Unix.waitpid [] process with
  | _, Unix.WEXITED 0 -> Some (String.trim text)
  | _ -> None

let checkout ~package repository commit =
  let target = source_directory commit in
  if not (Sys.file_exists target) then begin
    let staging = Printf.sprintf "%s.%d" target (Unix.getpid ()) in
    make_directory staging;
    (* Highest-priority attributes: no smudge filter or line ending conversion
       from the fetched .gitattributes runs at checkout. *)
    make_directory (Filename.concat repository "info");
    Out_channel.with_open_bin
      (Filename.concat (Filename.concat repository "info") "attributes")
      (fun channel ->
        output_string channel
          "* -filter -text -eol -ident -working-tree-encoding\n");
    match
      git
        [
          "--git-dir";
          repository;
          "--work-tree";
          staging;
          "-c";
          "core.bare=false";
          "checkout";
          "--quiet";
          "--force";
          commit;
          "--";
          manifest_file;
          "*.voxi";
        ]
    with
    | Some _ -> Sys.rename staging target
    | None -> fail ("cannot check out " ^ package ^ " at " ^ commit)
  end

let fetch_commit ~lock ~package ~url ~ref_ =
  let repository =
    Filename.concat
      (Filename.concat (cache ()) "git")
      (Digest.to_hex (Digest.string url) ^ ".git")
  in
  let pinned =
    List.find_map
      (fun (entry : locked) ->
        if entry.package = package && entry.url = url && entry.ref_ = ref_ then
          Some entry.commit
        else None)
      lock
  in
  match pinned with
  | Some commit when Sys.file_exists (source_directory commit) -> commit
  | _ ->
      let downloaded =
        if Sys.file_exists repository then
          git
            [
              "--git-dir";
              repository;
              "fetch";
              "--quiet";
              "--force";
              "--";
              url;
              "+refs/heads/*:refs/heads/*";
              "+refs/tags/*:refs/tags/*";
            ]
        else begin
          make_directory (Filename.dirname repository);
          git [ "clone"; "--bare"; "--quiet"; "--"; url; repository ]
        end
      in
      if downloaded = None then fail ("cannot fetch " ^ package ^ " from " ^ url);
      let wanted = Option.value pinned ~default:ref_ in
      let commit =
        match
          git
            [
              "--git-dir";
              repository;
              "rev-parse";
              "--verify";
              "--quiet";
              "--end-of-options";
              wanted ^ "^{commit}";
            ]
        with
        | Some commit -> commit
        | None -> fail (package ^ ": no commit " ^ wanted ^ " in " ^ url)
      in
      checkout ~package repository commit;
      commit

let locked_commit ~lock ~package ~url ~ref_ =
  match
    List.find_opt
      (fun (entry : locked) ->
        entry.package = package && entry.url = url && entry.ref_ = ref_)
      lock
  with
  | Some { commit; _ } when Sys.file_exists (source_directory commit) -> commit
  | _ -> fail ("package " ^ package ^ " is not fetched, run voxi fetch")

let real directory =
  try Unix.realpath directory
  with Unix.Unix_error _ -> fail ("no package directory " ^ directory)

let entry directory name =
  try Array.mem name (Sys.readdir directory) with Sys_error _ -> false

(* One copy of each package name in the whole graph, the root package
   included. The result maps the root directory of every package to the
   packages it requires, by name. *)
let resolve ~commit directory =
  let root = parse_manifest (Filename.concat directory manifest_file) in
  let chosen = Hashtbl.create 8 and visible = Hashtbl.create 8 in
  let pinned = ref [] in
  Hashtbl.add chosen root.name
    (real directory, "the root package", root.name, directory);
  let rec visit ~fetched ~directory manifest =
    if not (Hashtbl.mem visible directory) then begin
      Hashtbl.add visible directory [];
      let require ({ package; source; span } : requirement) =
        if entry directory package || entry directory (package ^ ".voxi") then
          at manifest.path manifest.text span (package ^ " is a package");
        let root, identity, described, git =
          match source with
          | Path path ->
              if fetched then
                at manifest.path manifest.text span
                  (manifest.name ^ " is fetched with git and cannot require "
                 ^ package ^ " by path");
              let root = Filename.concat directory path in
              (root, real root, "path " ^ path, false)
          | Git { url; ref_ } ->
              let found = commit ~package ~url ~ref_ in
              pinned := { package; url; ref_; commit = found } :: !pinned;
              ( source_directory found,
                url ^ " " ^ ref_,
                "git " ^ url ^ " " ^ ref_,
                true )
        in
        match Hashtbl.find_opt chosen package with
        | Some (other, other_described, by, _) when other <> identity ->
            fail
              (Printf.sprintf "%s is required as %s by %s and as %s by %s"
                 package other_described by described manifest.name)
        | Some (_, _, _, root) -> (package, root)
        | None ->
            Hashtbl.add chosen package (identity, described, manifest.name, root);
            let dependency =
              parse_manifest (Filename.concat root manifest_file)
            in
            if dependency.name <> package then
              fail
                (dependency.path ^ " declares package " ^ dependency.name
               ^ ", required as " ^ package);
            visit ~fetched:(fetched || git) ~directory:root dependency;
            (package, root)
      in
      Hashtbl.replace visible directory (List.map require manifest.requires)
    end
  in
  visit ~fetched:false ~directory root;
  (visible, List.sort_uniq compare !pinned)

let has_manifest directory =
  Sys.file_exists (Filename.concat directory manifest_file)

let lock_of directory = parse_lock (Filename.concat directory lock_file)

let packages directory =
  try
    let lock = lock_of directory in
    let visible, _ = resolve ~commit:(locked_commit ~lock) directory in
    Ok (fun root -> Option.value (Hashtbl.find_opt visible root) ~default:[])
  with Failed message -> Error message

let fetch directory =
  try
    let lock = lock_of directory in
    let _, pinned = resolve ~commit:(fetch_commit ~lock) directory in
    Out_channel.with_open_bin (Filename.concat directory lock_file)
      (fun channel ->
        List.iter
          (fun { package; url; ref_; commit } ->
            Printf.fprintf channel "%s %s %s %s\n" package url ref_ commit)
          pinned);
    Ok ()
  with Failed message -> Error message
