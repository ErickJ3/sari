open Manifest

let manifest_file = Manifest.manifest_file
let lock_file = Manifest.lock_file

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
      let visible, _ =
        Package_graph.resolve ~commit:(Git.locked_commit ~lock) directory
      in
      fun root -> Option.value (Hashtbl.find_opt visible root) ~default:[])

let fetch directory =
  guarded (fun () ->
      let lock = lock_of directory in
      let _, pinned =
        Package_graph.resolve ~commit:(Git.fetch_commit ~lock) directory
      in
      Git.write_file
        (Filename.concat directory lock_file)
        (String.concat ""
           (List.map
              (fun { package; url; ref_; commit } ->
                Printf.sprintf "%s %s %s %s\n" package url ref_ commit)
              pinned)))
