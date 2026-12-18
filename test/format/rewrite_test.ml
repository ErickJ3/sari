let failures = ref 0

let check name condition =
  if not condition then (
    incr failures;
    Printf.eprintf "FAIL %s\n" name)

let directory = Filename.temp_dir "rewrite_test" ""
let path = Filename.concat directory "Main.voxi"
let read () = In_channel.with_open_bin path In_channel.input_all

let write text =
  Out_channel.with_open_bin path (fun channel ->
      Out_channel.output_string channel text)

let entries () = List.sort compare (Array.to_list (Sys.readdir directory))

(* Each single write is capped below a megabyte, so this takes many. *)
let () =
  let text = String.init (1 lsl 20) (fun index -> Char.chr (index land 255)) in
  let descriptor = Unix.openfile path [ O_WRONLY; O_CREAT; O_TRUNC ] 0o644 in
  Rewrite.write_all descriptor text;
  Unix.close descriptor;
  check "write_all writes every byte" (read () = text)

(* A full pipe takes part of the text and then refuses the rest. *)
let () =
  let output, input = Unix.pipe () in
  Unix.set_nonblock input;
  check "write_all raises on a failed write"
    (match Rewrite.write_all input (String.make (1 lsl 20) 'x') with
    | () -> false
    | exception Unix.Unix_error ((EAGAIN | EWOULDBLOCK), _, _) -> true);
  Unix.close output;
  Unix.close input

let () =
  write "a = 1\n";
  Unix.utimes path 1000. 1000.;
  let before = Unix.lstat path in
  check "same stats are unchanged" (Rewrite.unchanged before (Unix.lstat path));
  write "a = 22\n";
  Unix.utimes path 1000. 1000.;
  check "a new size is a change"
    (not (Rewrite.unchanged before (Unix.lstat path)));
  write "a = 1\n";
  Unix.utimes path 2000. 2000.;
  check "a new mtime is a change"
    (not (Rewrite.unchanged before (Unix.lstat path)));
  let other = Filename.concat directory "Other.voxi" in
  Out_channel.with_open_bin other (fun channel ->
      Out_channel.output_string channel "a = 1\n");
  Unix.utimes other 1000. 1000.;
  Unix.rename other path;
  check "a new inode is a change"
    (not (Rewrite.unchanged before (Unix.lstat path)))

let () =
  write "a = 1\n";
  Unix.chmod path 0o755;
  let stats = Unix.lstat path in
  check "replace writes the text"
    (Rewrite.replace path stats "a = 2\n" = Ok () && read () = "a = 2\n");
  check "replace keeps the mode" ((Unix.lstat path).st_perm = 0o755);
  let stats = Unix.lstat path in
  write "a = 3\n";
  check "replace refuses a file that changed"
    (Rewrite.replace path stats "a = 4\n"
     = Error "changed while formatting, not written"
    && read () = "a = 3\n");
  check "replace leaves no temporary file" (entries () = [ "Main.voxi" ]);
  check "replace reports an error"
    (Result.is_error
       (Rewrite.replace
          (Filename.concat directory "missing/Main.voxi")
          stats ""))

let () =
  List.iter
    (fun name -> Sys.remove (Filename.concat directory name))
    (entries ());
  Sys.rmdir directory;
  if !failures > 0 then exit 1
