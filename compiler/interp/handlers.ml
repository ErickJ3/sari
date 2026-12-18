open Value
open Primitives

(* What [Files.read] and [Files.write] return on failure. *)
type file_problems = { system : Unix.error -> value; failed : string -> value }

(* A path with a zero byte names no file. runtime/handlers.c rejects it before
   any system call, so no prefix of it gets created here either. *)
let c_path path =
  if String.contains path '\000' then
    raise (Unix.Unix_error (Unix.ENOENT, "open", path));
  path

(* OCaml refuses to make a channel for a directory, with EINVAL, so a
   directory is caught first. *)
let read_file problems path =
  match
    let descriptor =
      Unix.openfile (c_path path) [ Unix.O_RDONLY; Unix.O_CLOEXEC ] 0
    in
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
        (Unix.openfile (c_path path)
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

let file_problems () =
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
  { system; failed }

let files () =
  let problems = file_problems () in
  [
    ("read", function1 (fun path -> read_file problems (text path)));
    ( "write",
      function2 (fun path contents ->
          write_file problems (text path) (text contents)) );
  ]

(* A name that is not UTF-8, as a Text: printable ASCII stays, a backslash
   doubles and every other byte is \xHH, as runtime/handlers.c writes it. *)
exception Unrepresentable of string

let unrepresentable name =
  let escaped = Buffer.create (String.length name) in
  String.iter
    (function
      | '\\' -> Buffer.add_string escaped "\\\\"
      | ' ' .. '~' as c -> Buffer.add_char escaped c
      | c -> Printf.bprintf escaped "\\x%02x" (Char.code c))
    name;
  "name is not valid UTF-8: " ^ Buffer.contents escaped

let sorted_entries path =
  let directory = Unix.opendir (c_path path) in
  let rec read names =
    match Unix.readdir directory with
    | "." | ".." -> read names
    | name -> read (name :: names)
    | exception End_of_file -> names
  in
  Fun.protect
    ~finally:(fun () -> Unix.closedir directory)
    (fun () -> List.sort String.compare (read []))

let is_directory path =
  match Unix.stat path with
  | { st_kind = Unix.S_DIR; _ } -> true
  | _ -> false
  | exception Unix.Unix_error _ -> false

let make_directory path =
  try Unix.mkdir path 0o777
  with Unix.Unix_error _ when is_directory path -> ()

(* Each prefix that ends before a slash first, as `mkdir -p` does. *)
let create_directories path =
  let path = c_path path in
  String.iteri
    (fun index c ->
      if c = '/' && index > 0 then make_directory (String.sub path 0 index))
    path;
  make_directory path

let dirs () =
  let { system; failed } = file_problems () in
  let file = constant "Dirs.File" and directory = constant "Dirs.Directory" in
  let link = constant "Dirs.Link" and other = constant "Dirs.Other" in
  let named name =
    if String.is_valid_utf_8 name then Text name
    else raise (Unrepresentable (unrepresentable name))
  in
  let attempt f =
    match f () with
    | value -> !ok value
    | exception Unix.Unix_error (error, _, _) -> !err (system error)
    | exception Unrepresentable reason -> !err (failed reason)
  in
  [
    ("current", function1 (fun _ -> attempt (fun () -> named (Unix.getcwd ()))));
    ( "entries",
      function1 (fun path ->
          attempt (fun () -> List (List.map named (sorted_entries (text path)))))
    );
    ( "kind",
      function1 (fun path ->
          attempt (fun () ->
              match (Unix.lstat (c_path (text path))).st_kind with
              | Unix.S_REG -> file
              | Unix.S_DIR -> directory
              | Unix.S_LNK -> link
              | Unix.S_CHR | Unix.S_BLK | Unix.S_FIFO | Unix.S_SOCK -> other))
    );
    ( "create",
      function1 (fun path ->
          attempt (fun () ->
              create_directories (text path);
              Unit)) );
  ]

(* A line without its LF, and without a CR right before that LF, as
   Text.lines splits; [None] at the end of the input. *)
let read_line () =
  let line = Buffer.create 128 in
  let rec next () =
    match In_channel.input_char stdin with
    | None ->
        if Buffer.length line = 0 then None else Some (Buffer.contents line)
    | Some '\n' ->
        let length = Buffer.length line in
        if length > 0 && Buffer.nth line (length - 1) = '\r' then
          Buffer.truncate line (length - 1);
        Some (Buffer.contents line)
    | Some c ->
        Buffer.add_char line c;
        next ()
  in
  next ()

let standard_input () =
  let failed =
    let make = unary "Stdin.Failed" in
    fun reason -> !err (make (Text reason))
  in
  [
    ( "line",
      function1 (fun _ ->
          match read_line () with
          | None -> !ok !nothing
          | Some line when String.is_valid_utf_8 line -> !ok (!just (Text line))
          | Some _ -> failed "not valid UTF-8"
          | exception Sys_error reason -> failed reason) );
  ]

(* The standard output of [Console.print] and [Stdout.write], buffered as
   runtime/io.c buffers it, so that a write fails at the same call in both
   backends: the buffer is written out each time it fills. A failing write
   raises [Unix.Unix_error] and drops the buffer and the rest of the text. *)
let output = Bytes.create 65536
let output_length = ref 0

let rec write_all descriptor bytes offset length =
  if length > 0 then
    match Unix.single_write descriptor bytes offset length with
    | written -> write_all descriptor bytes (offset + written) (length - written)
    | exception Unix.Unix_error (Unix.EINTR, _, _) ->
        write_all descriptor bytes offset length

let flush_output () =
  let length = !output_length in
  output_length := 0;
  write_all Unix.stdout output 0 length

let output_text text =
  let rec copy offset =
    let length =
      min (String.length text - offset) (Bytes.length output - !output_length)
    in
    Bytes.blit_string text offset output !output_length length;
    output_length := !output_length + length;
    if !output_length = Bytes.length output then flush_output ();
    if offset + length < String.length text then copy (offset + length)
  in
  copy 0

(* [voxi run] ignores SIGPIPE so that [Stdout.write] sees EPIPE.
   [Console.print] cannot return it, so it dies as the signal would have. *)
let console () =
  [
    ( "print",
      function1 (fun s ->
          (match
             output_text (text s);
             output_text "\n"
           with
          | () -> ()
          | exception Unix.Unix_error (Unix.EPIPE, _, _) ->
              Sys.set_signal Sys.sigpipe Sys.Signal_default;
              Unix.kill (Unix.getpid ()) Sys.sigpipe
          | exception Unix.Unix_error _ -> ());
          Unit) );
  ]

(* The [Ok ()] or [Err] of a write to a standard stream, whose module
   declares [Closed | Failed Text]. *)
let stream_result module_ =
  let closed = constant (module_ ^ ".Closed") in
  let failed = unary (module_ ^ ".Failed") in
  fun write ->
    match write () with
    | () -> !ok Unit
    | exception Unix.Unix_error (Unix.EPIPE, _, _) -> !err closed
    | exception Unix.Unix_error (error, _, _) ->
        !err (failed (Text (Unix.error_message error)))

let standard_output () =
  let result = stream_result "Stdout" in
  [
    ("write", function1 (fun s -> result (fun () -> output_text (text s))));
    ("flush", function1 (fun _ -> result flush_output));
  ]

let standard_error () =
  let result = stream_result "Stderr" in
  [
    ( "write",
      function1 (fun s ->
          let s = text s in
          result (fun () ->
              write_all Unix.stderr (Bytes.unsafe_of_string s) 0
                (String.length s))) );
  ]

let clock () =
  let duration = unary "Clock.Duration" in
  [
    ( "now",
      function1 (fun _ ->
          duration (Int (Int64.of_float (Unix.gettimeofday () *. 1000.)))) );
  ]

external monotonic_millis : unit -> int = "voxi_monotonic_millis" [@@noalloc]

let timer () =
  let duration = unary "Clock.Duration" in
  [
    ( "elapsed",
      function1 (fun _ -> duration (Int (Int64.of_int (monotonic_millis ()))))
    );
  ]

(* One GET through runtime/http.c, the client native programs use. *)
type http = Response of int * string | Timeout | Refused of string

external http_get : string -> http = "voxi_http_get"

let net () =
  let response = std "Net.Response" 2 in
  let timeout = constant "Net.Timeout" in
  let refused = unary "Net.Refused" in
  [
    ( "get",
      function1 (fun url ->
          match http_get (text url) with
          | Response (code, body) when String.is_valid_utf_8 body ->
              !ok (response [ Int (Int64.of_int code); Text body ])
          | Response _ -> !err (refused (Text "body is not valid UTF-8"))
          | Timeout -> !err timeout
          | Refused reason -> !err (refused (Text reason))) );
  ]

(* Each builder resolves the constructors it needs when it runs, so a std
   type that changed fails before the program starts. *)
let handlers =
  [
    ("Console.Console", console);
    ("Clock.Clock", clock);
    ("Timer.Timer", timer);
    ("Net.Net", net);
    ("Files.Files", files);
    ("Dirs.Dirs", dirs);
    ("Stdin.Stdin", standard_input);
    ("Stdout.Stdout", standard_output);
    ("Stderr.Stderr", standard_error);
  ]
