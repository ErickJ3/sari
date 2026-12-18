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
