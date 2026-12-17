open Value
open Primitives

(* What [Files.read] and [Files.write] return on failure. *)
type file_problems = { system : Unix.error -> value; failed : string -> value }

(* OCaml refuses to make a channel for a directory, with EINVAL, so a
   directory is caught first. *)
let read_file problems path =
  match
    let descriptor = Unix.openfile path [ Unix.O_RDONLY; Unix.O_CLOEXEC ] 0 in
    if (Unix.fstat descriptor).st_kind = Unix.S_DIR then (
      Unix.close descriptor;
      raise (Unix.Unix_error (Unix.EISDIR, "read", path)));
    let channel = Unix.in_channel_of_descr descriptor in
    Fun.protect
      ~finally:(fun () -> close_in_noerr channel)
      (fun () -> In_channel.input_all channel)
  with
  | contents when String.is_valid_utf_8 contents -> !ok (Text contents)
  | _ -> !err (problems.failed "not valid UTF-8")
  | exception Unix.Unix_error (error, _, _) -> !err (problems.system error)
  | exception Sys_error reason -> !err (problems.failed reason)

let write_file problems path contents =
  match
    let channel =
      Unix.out_channel_of_descr
        (Unix.openfile path
           [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC; Unix.O_CLOEXEC ]
           0o666)
    in
    Fun.protect
      ~finally:(fun () -> close_out_noerr channel)
      (fun () ->
        Out_channel.output_string channel contents;
        Out_channel.flush channel)
  with
  | () -> !ok Unit
  | exception Unix.Unix_error (error, _, _) -> !err (problems.system error)
  | exception Sys_error reason -> !err (problems.failed reason)

let files () =
  let missing = constant "Files.Missing" in
  let denied = constant "Files.Denied" in
  let failed =
    let make = unary "Files.Failed" in
    fun reason -> make (Text reason)
  in
  let system = function
    | Unix.ENOENT -> missing
    | Unix.EACCES | Unix.EPERM -> denied
    | Unix.EISDIR -> failed "is a directory"
    | error -> failed (Unix.error_message error)
  in
  let problems = { system; failed } in
  [
    ("read", function1 (fun path -> read_file problems (text path)));
    ( "write",
      function2 (fun path contents ->
          write_file problems (text path) (text contents)) );
  ]

let console () =
  [
    ( "print",
      function1 (fun s ->
          print_string (text s);
          print_char '\n';
          Unit) );
  ]

let clock () =
  let duration = unary "Clock.Duration" in
  [
    ( "now",
      function1 (fun _ ->
          duration (Int (Int64.of_float (Unix.gettimeofday () *. 1000.)))) );
  ]

let net () =
  let refused = unary "Net.Refused" (Text "network access is not available") in
  [ ("get", function1 (fun _ -> !err refused)) ]

(* Each builder resolves the constructors it needs when it runs, so a std
   type that changed fails before the program starts. *)
let handlers =
  [
    ("Console.Console", console);
    ("Clock.Clock", clock);
    ("Net.Net", net);
    ("Files.Files", files);
  ]
