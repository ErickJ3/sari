open Manifest

let cache () =
  match (Sys.getenv_opt "SARI_CACHE", Sys.getenv_opt "XDG_CACHE_HOME") with
  | Some directory, _ when directory <> "" -> directory
  | _, Some directory when directory <> "" -> Filename.concat directory "sari"
  | _ -> (
      match Sys.getenv_opt "HOME" with
      | Some home -> Filename.concat (Filename.concat home ".cache") "sari"
      | None -> fail "cannot find a cache directory: set SARI_CACHE")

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

(* The paths a tree may bring: sari.pkg at the root and .sari files, each a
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
        Filename.check_suffix file ".sari"
        && module_name (Filename.chop_suffix file ".sari")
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
              "--prune";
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
  | _ -> fail ("package " ^ package ^ " is not fetched, run sari fetch")
