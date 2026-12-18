open Manifest

let manifest_file = Manifest.manifest_file
let lock_file = Manifest.lock_file

let has_manifest directory =
  Sys.file_exists (Filename.concat directory manifest_file)

(* The search climbs the physical parents of the file, so a path through a
   symbolic link finds the package the file lives in. The root keeps the
   spelling of the given path when that names the same directory, so module
   paths in messages stay relative; otherwise it is the real path. *)
let enclosing directory =
  let real directory =
    try Some (Unix.realpath directory) with Unix.Unix_error _ -> None
  in
  let spelled_parent directory =
    match Filename.basename directory with
    | "." when directory = Filename.current_dir_name -> Filename.parent_dir_name
    | "." | ".." -> Filename.concat directory Filename.parent_dir_name
    | _ -> Filename.dirname directory
  in
  let rec up spelled physical =
    if has_manifest physical then
      Some (if real spelled = Some physical then spelled else physical)
    else
      let parent = Filename.dirname physical in
      if parent = physical then None else up (spelled_parent spelled) parent
  in
  Option.bind (real directory) (up directory)

let root file = enclosing (Filename.dirname file)

(* Directory links are not followed: one may lead out of the package or back
   up to an ancestor, and module lookup never goes through one either. *)
let sources root =
  let real path =
    try Some (Unix.realpath path) with Unix.Unix_error _ -> None
  in
  let cache = try real (Git.cache ()) with Failed _ -> None in
  let kind path =
    try Some (Unix.lstat path).st_kind with Unix.Unix_error _ -> None
  in
  let is_file path =
    try (Unix.stat path).st_kind = S_REG with Unix.Unix_error _ -> false
  in
  let rec walk relative =
    let directory =
      if relative = "" then root else Filename.concat root relative
    in
    Sys.readdir directory |> Array.to_list
    |> List.concat_map (fun name ->
        let relative =
          if relative = "" then name else Filename.concat relative name
        in
        let path = Filename.concat root relative in
        if String.starts_with ~prefix:"." name then []
        else
          match kind path with
          | Some S_DIR
            when (not (has_manifest path))
                 && (cache = None || real path <> cache) ->
              walk relative
          | Some (S_REG | S_LNK)
            when Filename.check_suffix name ".voxi" && is_file path ->
              [ relative ]
          | _ -> [])
  in
  walk "" |> List.sort compare
  |> List.map (fun relative ->
      if root = Filename.current_dir_name then relative
      else Filename.concat root relative)

let lock_of directory = parse_lock (Filename.concat directory lock_file)

let guarded run =
  try Ok (run ()) with
  | Failed message | Sys_error message -> Error message
  | Unix.Unix_error (error, _, argument) ->
      Error (argument ^ ": " ^ Unix.error_message error)

let packages directory =
  guarded (fun () ->
      let lock = lock_of directory in
      let visible, _ =
        Package_graph.resolve ~commit:(Git.locked_commit ~lock) directory
      in
      fun root -> Option.value (Hashtbl.find_opt visible root) ~default:[])

let write_lock directory pinned =
  Git.write_file
    (Filename.concat directory lock_file)
    (String.concat ""
       (List.map
          (fun { package; url; ref_; commit } ->
            Printf.sprintf "%s %s %s %s\n" package url ref_ commit)
          pinned))

let fetch_with lock directory =
  snd (Package_graph.resolve ~commit:(Git.fetch_commit ~lock) directory)

let fetch directory =
  guarded (fun () ->
      write_lock directory (fetch_with (lock_of directory) directory))

let fetch_locked directory =
  guarded (fun () ->
      let path = Filename.concat directory lock_file in
      if kind path = None then fail (path ^ " is missing, run voxi fetch");
      let lock = parse_lock path in
      let commit ~package ~url ~ref_ =
        let pins (entry : locked) =
          entry.package = package && entry.url = url && entry.ref_ = ref_
        in
        if not (List.exists pins lock) then
          fail
            (Printf.sprintf "%s has no line for %s %s %s, run voxi fetch" path
               package url ref_);
        Git.fetch_commit ~lock ~package ~url ~ref_
      in
      let _, pinned = Package_graph.resolve ~commit directory in
      match List.find_opt (fun entry -> not (List.mem entry pinned)) lock with
      | Some entry ->
          fail
            (Printf.sprintf
               "%s pins %s, which no manifest requires, run voxi fetch" path
               entry.package)
      | None -> ())

(* Every other line of the lock stays a pin, so only NAME, and the packages
   its new commit brings, are resolved again. A dependency of the new commit
   that disagrees with a requirement elsewhere fails in Package_graph before
   the lock is written. *)
let update directory name =
  guarded (fun () ->
      let lock =
        List.filter
          (fun (entry : locked) -> entry.package <> name)
          (lock_of directory)
      in
      let pinned =
        try fetch_with lock directory
        with Failed message -> fail ("cannot update " ^ name ^ ": " ^ message)
      in
      if not (List.exists (fun (entry : locked) -> entry.package = name) pinned)
      then fail (name ^ " is not a git dependency of " ^ directory);
      write_lock directory pinned)

let main_module name =
  Printf.sprintf
    {|greeting : Text -> Text
greeting name = "Hello from {name}!"

main : Console => List Text -> ()
main _ = Console.print (greeting "%s")

test "greeting names the package" = greeting "%s" == "Hello from %s!"
|}
    name name name

let init name =
  guarded (fun () ->
      check_package_name name;
      (try Unix.mkdir name 0o777
       with Unix.Unix_error (Unix.EEXIST, _, _) ->
         fail (name ^ " already exists"));
      List.iter
        (fun (file, text) ->
          Out_channel.with_open_gen
            [ Open_wronly; Open_creat; Open_excl; Open_binary ] 0o644
            (Filename.concat name file) (fun channel ->
              Out_channel.output_string channel text))
        [
          (manifest_file, "package " ^ name ^ "\n");
          ("main.voxi", main_module name);
        ])
