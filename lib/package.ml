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

let cache () =
  match (Sys.getenv_opt "VOXI_CACHE", Sys.getenv_opt "XDG_CACHE_HOME") with
  | Some directory, _ when directory <> "" -> directory
  | _, Some directory when directory <> "" -> Filename.concat directory "voxi"
  | _ -> (
      match Sys.getenv_opt "HOME" with
      | Some home -> Filename.concat (Filename.concat home ".cache") "voxi"
      | None -> fail "cannot find a cache directory: set VOXI_CACHE")

let url_key url = Digest.to_hex (Digest.string url)

let repository_directory url =
  Filename.concat (Filename.concat (cache ()) "git") (url_key url ^ ".git")

(* Keyed by URL too, so a lock line cannot pick a tree fetched from another
   repository. *)
let source_directory url commit =
  List.fold_left Filename.concat (cache ()) [ "src"; url_key url; commit ]

let rec make_directory path =
  if not (Sys.file_exists path) then begin
    make_directory (Filename.dirname path);
    try Unix.mkdir path 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
  end

let rec remove_tree path =
  match kind path with
  | None -> ()
  | Some Unix.S_DIR ->
      Array.iter
        (fun name -> remove_tree (Filename.concat path name))
        (Sys.readdir path);
      Unix.rmdir path
  | Some _ -> Unix.unlink path

(* Written to a new file next to the target, then renamed over it, so a
   symbolic link at the target is never followed. O_EXCL refuses an existing
   name, a dangling link included. *)
let write_file path text =
  (match kind path with
  | None | Some Unix.S_REG -> ()
  | Some _ -> fail (path ^ " is not a regular file"));
  let rec create attempt =
    let name = Printf.sprintf "%s.%d.%d.tmp" path (Unix.getpid ()) attempt in
    try (name, Unix.openfile name [ O_WRONLY; O_CREAT; O_EXCL; O_CLOEXEC ] 0o644)
    with Unix.Unix_error (Unix.EEXIST, _, _) when attempt < 100 ->
      create (attempt + 1)
  in
  let name, descriptor = create 0 in
  Fun.protect
    ~finally:(fun () -> if Sys.file_exists name then Sys.remove name)
    (fun () ->
      let channel = Unix.out_channel_of_descr descriptor in
      Out_channel.output_string channel text;
      Out_channel.close channel;
      Unix.rename name path)

let git_environment extra =
  let inherited =
    List.filter
      (fun binding ->
        not
          (String.starts_with ~prefix:"GIT_" binding
          || String.starts_with ~prefix:"SSH_ASKPASS" binding))
      (Array.to_list (Unix.environment ()))
  in
  Array.of_list
    (inherited
    @ [
        "GIT_CONFIG_GLOBAL=/dev/null";
        "GIT_CONFIG_NOSYSTEM=1";
        "GIT_TERMINAL_PROMPT=0";
        (* Set and empty: git then asks no program, not even SSH_ASKPASS. *)
        "GIT_ASKPASS=";
      ]
    @ extra)

(* Fixed argv and no shell. No user configuration, hooks, symlinks, submodules,
   prompts, credential helpers, redirects or transport other than https, so
   fetching never runs a package's code. *)
let git ?(environment = []) ?(quiet = false) arguments =
  let settings =
    [
      "core.hooksPath=/dev/null";
      "core.symlinks=false";
      "core.protectHFS=true";
      "core.protectNTFS=true";
      "core.askPass=";
      "credential.helper=";
      "credential.interactive=false";
      "http.followRedirects=false";
      "transfer.fsckObjects=true";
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
  let errors =
    if quiet then Unix.openfile "/dev/null" [ O_WRONLY; O_CLOEXEC ] 0
    else Unix.stderr
  in
  let process =
    try
      Unix.create_process_env "git" argv
        (git_environment environment)
        Unix.stdin input errors
    with Unix.Unix_error (error, _, _) ->
      Unix.close input;
      Unix.close output;
      if quiet then Unix.close errors;
      fail ("cannot run git: " ^ Unix.error_message error)
  in
  Unix.close input;
  if quiet then Unix.close errors;
  let channel = Unix.in_channel_of_descr output in
  let text = In_channel.input_all channel in
  In_channel.close channel;
  match Unix.waitpid [] process with
  | _, Unix.WEXITED 0 -> Some text
  | _ -> None

let reachable repository commit =
  match
    git ~quiet:true
      [
        "--git-dir";
        repository;
        "for-each-ref";
        "--format=%(refname)";
        "--contains";
        commit;
      ]
  with
  | Some refs -> String.trim refs <> ""
  | None -> false

(* The paths a tree may bring: voxi.pkg at the root and .voxi files, each a
   regular blob, with no two paths that one case-insensitive file system
   would merge. *)
let module_name segment =
  segment <> ""
  && (match segment.[0] with 'A' .. 'Z' -> true | _ -> false)
  && String.for_all
       (function
         | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' -> true | _ -> false)
       segment

(* Only ASCII module names reach the disk, so no Unicode case folding or
   normalization of the file system can merge two paths. *)
let module_path path =
  let rec segments = function
    | [] -> false
    | [ file ] ->
        Filename.check_suffix file ".voxi"
        && module_name (Filename.chop_suffix file ".voxi")
    | directory :: rest -> module_name directory && segments rest
  in
  segments (String.split_on_char '/' path)

let tree_files ~package repository commit =
  let listing =
    match
      git
        [
          "--git-dir"; repository; "ls-tree"; "-r"; "-z"; "--full-tree"; commit;
        ]
    with
    | Some listing -> listing
    | None -> fail ("cannot list " ^ package ^ " at " ^ commit)
  in
  let files =
    List.filter_map
      (fun entry ->
        match String.index_opt entry '\t' with
        | None -> None
        | Some tab ->
            let path =
              String.sub entry (tab + 1) (String.length entry - tab - 1)
            in
            if path = manifest_file || module_path path then
              match String.split_on_char ' ' (String.sub entry 0 tab) with
              | [ ("100644" | "100755"); "blob"; _ ] -> Some path
              | _ -> fail (package ^ ": " ^ path ^ " is not a regular file")
            else None)
      (String.split_on_char '\000' listing)
  in
  if not (List.mem manifest_file files) then
    fail (package ^ " has no " ^ manifest_file ^ " at " ^ commit);
  let seen = Hashtbl.create 64 in
  List.iter
    (fun path ->
      let rec prefixes built = function
        | [] -> ()
        | segment :: rest ->
            let prefix =
              if built = "" then segment else built ^ "/" ^ segment
            in
            let folded = String.lowercase_ascii prefix in
            (match Hashtbl.find_opt seen folded with
            | Some other when other <> prefix ->
                fail
                  (Printf.sprintf "%s: %s and %s differ only in case" package
                     other prefix)
            | _ -> Hashtbl.replace seen folded prefix);
            prefixes prefix rest
      in
      prefixes "" (String.split_on_char '/' path))
    files;
  files

let checkout ~package ~url repository commit =
  let target = source_directory url commit in
  if not (Sys.file_exists target) then begin
    let files = tree_files ~package repository commit in
    let staging = Printf.sprintf "%s.%d" target (Unix.getpid ()) in
    let index = staging ^ ".index" and pathspecs = staging ^ ".paths" in
    let clean () = List.iter remove_tree [ staging; index; pathspecs ] in
    clean ();
    Fun.protect ~finally:clean (fun () ->
        make_directory staging;
        (* Highest-priority attributes: no smudge filter or line ending
           conversion from the fetched .gitattributes runs at checkout. *)
        make_directory (Filename.concat repository "info");
        write_file
          (Filename.concat (Filename.concat repository "info") "attributes")
          "* -filter -text -eol -ident -working-tree-encoding\n";
        write_file pathspecs
          (String.concat ""
             (List.map (fun path -> ":(literal)" ^ path ^ "\000") files));
        if
          git
            ~environment:[ "GIT_INDEX_FILE=" ^ index ]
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
              "--pathspec-from-file=" ^ pathspecs;
              "--pathspec-file-nul";
              commit;
            ]
          = None
        then fail ("cannot check out " ^ package ^ " at " ^ commit);
        List.iter
          (fun path -> Unix.chmod (Filename.concat staging path) 0o644)
          files;
        ignore (parse_manifest (Filename.concat staging manifest_file));
        try Unix.rename staging target
        with Unix.Unix_error _ when Sys.file_exists target -> ())
  end

let not_reachable ~package ~url commit =
  fail
    (Printf.sprintf "%s: commit %s of %s is on no branch or tag of %s" package
       commit lock_file url)

let fetch_commit ~lock ~package ~url ~ref_ =
  let repository = repository_directory url in
  let pinned =
    List.find_map
      (fun (entry : locked) ->
        if entry.package = package && entry.url = url && entry.ref_ = ref_ then
          Some entry.commit
        else None)
      lock
  in
  match pinned with
  | Some commit
    when Sys.file_exists (source_directory url commit)
         && reachable repository commit ->
      commit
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
          let staging = Printf.sprintf "%s.%d" repository (Unix.getpid ()) in
          remove_tree staging;
          Fun.protect
            ~finally:(fun () -> remove_tree staging)
            (fun () ->
              let cloned =
                git [ "clone"; "--bare"; "--quiet"; "--"; url; staging ]
              in
              (try Unix.rename staging repository
               with Unix.Unix_error _ when Sys.file_exists repository -> ());
              cloned)
        end
      in
      if downloaded = None then fail ("cannot fetch " ^ package ^ " from " ^ url);
      let commit =
        match pinned with
        | Some commit ->
            if not (reachable repository commit) then
              not_reachable ~package ~url commit;
            commit
        | None -> (
            match
              git
                [
                  "--git-dir";
                  repository;
                  "rev-parse";
                  "--verify";
                  "--quiet";
                  "--end-of-options";
                  ref_ ^ "^{commit}";
                ]
            with
            | Some commit when is_commit (String.trim commit) ->
                String.trim commit
            | Some commit when is_hex 64 (String.trim commit) ->
                fail (package ^ ": SHA-256 repositories are not supported")
            | _ -> fail (package ^ ": no commit " ^ ref_ ^ " in " ^ url))
      in
      checkout ~package ~url repository commit;
      commit

let locked_commit ~lock ~package ~url ~ref_ =
  match
    List.find_opt
      (fun (entry : locked) ->
        entry.package = package && entry.url = url && entry.ref_ = ref_)
      lock
  with
  | Some { commit; _ } when Sys.file_exists (source_directory url commit) ->
      if not (reachable (repository_directory url) commit) then
        not_reachable ~package ~url commit;
      commit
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
        if
          entry directory package
          && kind (Filename.concat directory package) = Some Unix.S_DIR
          || entry directory (package ^ ".voxi")
        then at manifest.path manifest.text span (package ^ " is a package");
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
              ( source_directory url found,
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

let guarded run =
  try Ok (run ()) with
  | Failed message | Sys_error message -> Error message
  | Unix.Unix_error (error, _, argument) ->
      Error (argument ^ ": " ^ Unix.error_message error)

let packages directory =
  guarded (fun () ->
      let lock = lock_of directory in
      let visible, _ = resolve ~commit:(locked_commit ~lock) directory in
      fun root -> Option.value (Hashtbl.find_opt visible root) ~default:[])

let fetch directory =
  guarded (fun () ->
      let lock = lock_of directory in
      let _, pinned = resolve ~commit:(fetch_commit ~lock) directory in
      write_file
        (Filename.concat directory lock_file)
        (String.concat ""
           (List.map
              (fun { package; url; ref_; commit } ->
                Printf.sprintf "%s %s %s %s\n" package url ref_ commit)
              pinned)))
