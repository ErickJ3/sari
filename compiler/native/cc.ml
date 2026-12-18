type failure = No_compiler of string | Compiler_failed

(* [CC] is a shell command, as in make: [ccache cc] and quoted paths work.
   The flags voxi adds come after its words and win, because
   -ffp-contract=off is part of the semantics of Float. A debug build takes
   -O1: a third faster to compile than -O2 with the same stack frames,
   where -O0 frames are up to four times larger and overflow sooner. *)
let compile ?(libraries = []) ~debug ~c_file ~output () =
  let cc =
    match Sys.getenv_opt "CC" with
    | Some cc when String.trim cc <> "" -> cc
    | _ -> "cc"
  in
  let command =
    [
      "/bin/sh";
      "-c";
      cc ^ " \"$@\"";
      "sh";
      (if debug then "-O1" else "-O2");
      "-std=c11";
      "-ffp-contract=off";
      "-w";
      "-o";
      output;
      c_file;
      "-lm";
      "-pthread";
    ]
    @ libraries
  in
  match
    Unix.create_process "/bin/sh" (Array.of_list command) Unix.stdin Unix.stdout
      Unix.stderr
  with
  | exception Unix.Unix_error _ -> Error (No_compiler cc)
  | pid -> (
      match snd (Unix.waitpid [] pid) with
      | WEXITED 0 -> Ok ()
      | WEXITED (126 | 127) -> Error (No_compiler cc)
      | _ -> Error Compiler_failed)

(* Why [output] cannot be written, checked before the C compiler runs so
   that the failure is the user's, not the compiler's. *)
let unwritable output =
  let check path permissions =
    match Unix.access path permissions with
    | () -> None
    | exception Unix.Unix_error (error, _, _) -> Some (Unix.error_message error)
  in
  match check (Filename.dirname output) [ Unix.W_OK; Unix.X_OK ] with
  | Some reason -> Some reason
  | None when Sys.file_exists output -> check output [ Unix.W_OK ]
  | None -> None
