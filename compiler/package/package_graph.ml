open Manifest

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
          || entry directory (package ^ ".sari")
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
              ( Git.source_directory url found,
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
