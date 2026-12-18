let write_all descriptor text =
  let rec from offset =
    if offset < String.length text then
      from
        (offset
        + Unix.single_write_substring descriptor text offset
            (String.length text - offset))
  in
  from 0

let unchanged (before : Unix.stats) (after : Unix.stats) =
  before.st_dev = after.st_dev
  && before.st_ino = after.st_ino
  && before.st_size = after.st_size
  && before.st_mtime = after.st_mtime
  && before.st_ctime = after.st_ctime

(* The temporary name starts with a dot and ends in .tmp, so a crash that
   leaves it behind never adds a source to the package. *)
let replace path (stats : Unix.stats) text =
  match
    Filename.temp_file ~temp_dir:(Filename.dirname path)
      ("." ^ Filename.basename path)
      ".tmp"
  with
  | exception Sys_error message -> Error message
  | temporary ->
      let write () =
        let descriptor = Unix.openfile temporary [ O_WRONLY; O_TRUNC ] 0 in
        Fun.protect
          ~finally:(fun () -> Unix.close descriptor)
          (fun () ->
            Unix.fchmod descriptor stats.st_perm;
            write_all descriptor text;
            Unix.fsync descriptor);
        (* shortcut: a save between this stat and the rename is still lost;
           POSIX has no rename that checks its target. *)
        if unchanged stats (Unix.lstat path) then (
          Unix.rename temporary path;
          Ok ())
        else Error "changed while formatting, not written"
      in
      let result =
        try write () with
        | Unix.Unix_error (error, _, _) -> Error (Unix.error_message error)
        | Sys_error message -> Error message
      in
      (try if Sys.file_exists temporary then Sys.remove temporary
       with Sys_error _ -> ());
      result
