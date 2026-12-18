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
let open_file path =
  let descriptor =
    Unix.openfile (c_path path) [ Unix.O_RDONLY; Unix.O_CLOEXEC ] 0
  in
  if (Unix.fstat descriptor).st_kind = Unix.S_DIR then (
    Unix.close descriptor;
    raise (Unix.Unix_error (Unix.EISDIR, "read", path)));
  descriptor

let read_file problems path =
  match
    let descriptor = open_file path in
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

let with_file path f =
  let descriptor = open_file path in
  Fun.protect
    ~finally:(fun () -> Unix.close descriptor)
    (fun () -> f descriptor)

(* The next [size] bytes, fewer only at the end of the file. *)
let read_chunk descriptor size =
  let piece = Bytes.create (min size 65536) in
  let chunk = Buffer.create (Bytes.length piece) in
  let rec fill () =
    let wanted = min (Bytes.length piece) (size - Buffer.length chunk) in
    if wanted > 0 then
      match Unix.read descriptor piece 0 wanted with
      | 0 -> ()
      | got ->
          Buffer.add_subbytes chunk piece 0 got;
          fill ()
  in
  fill ();
  Buffer.contents chunk

let fold_file path size state step =
  with_file path (fun descriptor ->
      let rec next state =
        let chunk = read_chunk descriptor size in
        if chunk = "" then state
        else
          match apply step [ state; Bytes chunk ] with
          | Data { name = "Blobs.Continue"; arguments = [ state ]; _ }
            when String.length chunk = size ->
              next state
          | Data { arguments = [ state ]; _ } -> state
          | _ -> assert false
      in
      next state)

exception Not_replaced of string

(* A new hidden file next to the path: .NAME.PID.COUNT.tmp, so that a crash
   that leaves it behind adds no source to a package. *)
let temporaries = ref 0

let rec create_temporary path =
  incr temporaries;
  let directory, name =
    match String.rindex_opt path '/' with
    | Some slash ->
        ( String.sub path 0 (slash + 1),
          String.sub path (slash + 1) (String.length path - slash - 1) )
    | None -> ("", path)
  in
  let temporary =
    Printf.sprintf "%s.%s.%d.%d.tmp" directory name (Unix.getpid ())
      !temporaries
  in
  match
    Unix.openfile temporary
      [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL; Unix.O_CLOEXEC ]
      0o666
  with
  | descriptor -> (temporary, descriptor)
  | exception Unix.Unix_error (Unix.EEXIST, _, _) -> create_temporary path

let write_all descriptor text =
  let rec from offset =
    if offset < String.length text then
      from
        (offset
        + Unix.single_write_substring descriptor text offset
            (String.length text - offset))
  in
  from 0

let replace_file path contents =
  let path = c_path path in
  let kept =
    match Unix.lstat path with
    | { st_kind = Unix.S_DIR; _ } ->
        raise (Unix.Unix_error (Unix.EISDIR, "replace", path))
    | { st_kind = Unix.S_LNK; _ } -> raise (Not_replaced "is a symbolic link")
    | { st_perm; _ } -> Some st_perm
    | exception Unix.Unix_error (Unix.ENOENT, _, _) -> None
  in
  let temporary, descriptor = create_temporary path in
  let finish () =
    (match
       write_all descriptor contents;
       Unix.fsync descriptor;
       (* After the writes, which clear setuid and setgid for a non-root
          owner. *)
       Option.iter (Unix.fchmod descriptor) kept
     with
    | () -> Unix.close descriptor
    | exception error ->
        Unix.close descriptor;
        raise error);
    Unix.rename temporary path
  in
  try finish ()
  with error ->
    (try Unix.unlink temporary with Unix.Unix_error _ -> ());
    raise error

let blobs () =
  let problems = file_problems () in
  let attempt f =
    match f () with
    | value -> !ok value
    | exception Unix.Unix_error (error, _, _) -> !err (problems.system error)
    | exception Not_replaced reason -> !err (problems.failed reason)
  in
  (* Int64.to_int drops the top bit, so a larger size is capped first. *)
  let size n = if n > Int64.of_int max_int then max_int else Int64.to_int n in
  let fold path chunk_size state step =
    if chunk_size <= 0L then !err (problems.failed "chunk size is not positive")
    else attempt (fun () -> fold_file (text path) (size chunk_size) state step)
  in
  [
    ( "read",
      function1 (fun path ->
          attempt (fun () ->
              Bytes (with_file (text path) (fun d -> read_chunk d max_int)))) );
    ( "write",
      function2 (fun path contents ->
          write_file problems (text path) (bytes contents)) );
    ( "fold",
      Function
        ( 4,
          function
          | [ path; chunk_size; state; step ] ->
              Done (fold path (int chunk_size) state step)
          | _ -> assert false ) );
    ( "replace",
      function2 (fun path contents ->
          attempt (fun () ->
              replace_file (text path) (bytes contents);
              Unit)) );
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

(* [sari run] ignores SIGPIPE so that [Stdout.write] sees EPIPE.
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

external monotonic_millis : unit -> int = "sari_monotonic_millis" [@@noalloc]

let timer () =
  let duration = unary "Clock.Duration" in
  [
    ( "elapsed",
      function1 (fun _ -> duration (Int (Int64.of_int (monotonic_millis ()))))
    );
    ( "sleep",
      function1 (fun span ->
          Unix.sleepf (Int64.to_float (int (field span "millis")) /. 1000.);
          Unit) );
  ]

(* A name with = or a zero byte would match the wrong entry of environ, or
   be cut short, in runtime/handlers.c. *)
let valid_variable name =
  name <> "" && not (String.contains name '=' || String.contains name '\000')

let env () =
  [
    ( "get",
      function1 (fun name ->
          let name = text name in
          match if valid_variable name then Sys.getenv_opt name else None with
          | Some value when String.is_valid_utf_8 value -> !just (Text value)
          | _ -> !nothing) );
  ]

(* One GET through runtime/http.c, the client native programs use. *)
type http = Response of int * string | Timeout | Refused of string

external http_get : string -> http = "sari_http_get"

(* The GETs of the URLs through runtime/http.c, at most [limit] at a time;
   a negative [deadline] in milliseconds means none. *)
external http_get_all : string array -> int -> int -> http array
  = "sari_http_get_all"

(* The Net.get result of an [http]. *)
let net_result () =
  let response = std "Net.Response" 2 in
  let timeout = constant "Net.Timeout" in
  let refused = unary "Net.Refused" in
  function
  | Response (code, body) when String.is_valid_utf_8 body ->
      !ok (response [ Int (Int64.of_int code); Text body ])
  | Response _ -> !err (refused (Text "body is not valid UTF-8"))
  | Timeout -> !err timeout
  | Refused reason -> !err (refused (Text reason))

let net () =
  let result = net_result () in
  [ ("get", function1 (fun url -> result (http_get (text url)))) ]

(* Int64.to_int drops the top bit, so a value out of range is capped
   first. *)
let small n =
  if n > Int64.of_int max_int then max_int
  else if n < Int64.of_int min_int then min_int
  else Int64.to_int n

let optional = function
  | Data { name = "Prelude.Just"; arguments = [ v ]; _ } -> Some v
  | _ -> None

(* The milliseconds of a [Maybe Clock.Duration], 0 for a negative one and
   -1 for none. *)
let deadline_millis value =
  match optional value with
  | Some duration -> max 0 (small (int (field duration "millis")))
  | None -> -1

let fetch () =
  let result = net_result () in
  let bad_limit = unary "Fetch.BadLimit" in
  let get_all limit deadline requests =
    if int limit < 1L then !err (bad_limit limit)
    else
      let urls =
        Array.of_list
          (List.map (fun request -> text (field request "url")) (list requests))
      in
      let results =
        http_get_all urls (small (int limit)) (deadline_millis deadline)
      in
      !ok (List (List.map result (Array.to_list results)))
  in
  [ ("get_all", function3 get_all) ]

(* One child through runtime/process.c, the runner native programs use. *)
type command = {
  program : string;
  arguments : string array;
  directory : string option;
  inherit_ : bool;
  variables : (string * string) array;
  input : string;
  limit : int;
  deadline : int;
  discard_stdout : bool;
  discard_stderr : bool;
}

type usage = {
  wall : int;
  user : int;
  system : int;
  peak_bytes : int;
  minor_faults : int;
  major_faults : int;
  voluntary_switches : int;
  involuntary_switches : int;
}

type start_problem = Missing | Denied | Failed of string

type process =
  | Finished of {
      signaled : bool;
      status : int;
      stdout : string;
      stderr : string;
      truncated : bool;
      timed_out : bool;
      usage : usage;
    }
  | Not_started of start_problem
  | No_directory of start_problem

external run_process : command -> process = "sari_process_run"

let process () =
  let finished = std "Process.Finished" 6 in
  let usage = std "Process.Usage" 8 in
  let duration = unary "Clock.Duration" in
  let number n = Int (Int64.of_int n) in
  let exited = unary "Process.Exited" and signaled = unary "Process.Signaled" in
  let problem missing denied failed = function
    | Missing -> missing
    | Denied -> denied
    | Failed reason -> failed (Text reason)
  in
  let not_started =
    problem
      (constant "Process.Missing")
      (constant "Process.Denied")
      (unary "Process.Failed")
  in
  let directory =
    let make = unary "Process.Directory" in
    fun reason ->
      make
        (problem (constant "Files.Missing") (constant "Files.Denied")
           (unary "Files.Failed") reason)
  in
  let run command =
    let pair = function
      | Tuple [ name; value ] -> (text name, text value)
      | _ -> assert false
    in
    let inherit_, variables =
      match field command "environment" with
      | Data { name; arguments = [ pairs ]; _ } ->
          (name = "Process.Inherit", Array.of_list (List.map pair (list pairs)))
      | _ -> assert false
    in
    let discard stream =
      match field command stream with
      | Data { name; _ } -> name = "Process.Discard"
      | _ -> assert false
    in
    let deadline = deadline_millis (field command "deadline") in
    match
      run_process
        {
          program = text (field command "program");
          arguments =
            Array.of_list (List.map text (list (field command "arguments")));
          directory = Option.map text (optional (field command "directory"));
          inherit_;
          variables;
          input = bytes (field command "input");
          limit = small (int (field command "limit"));
          deadline;
          discard_stdout = discard "stdout";
          discard_stderr = discard "stderr";
        }
    with
    | Finished f ->
        !ok
          (finished
             [
               (if f.signaled then signaled else exited)
                 (Int (Int64.of_int f.status));
               Bytes f.stdout;
               Bytes f.stderr;
               bool f.truncated;
               bool f.timed_out;
               usage
                 [
                   duration (number f.usage.wall);
                   duration (number f.usage.user);
                   duration (number f.usage.system);
                   number f.usage.peak_bytes;
                   number f.usage.minor_faults;
                   number f.usage.major_faults;
                   number f.usage.voluntary_switches;
                   number f.usage.involuntary_switches;
                 ];
             ])
    | Not_started reason -> !err (not_started reason)
    | No_directory reason -> !err (directory reason)
  in
  [ ("run", function1 run) ]

(* Each builder resolves the constructors it needs when it runs, so a std
   type that changed fails before the program starts. *)
let handlers =
  [
    ("Console.Console", console);
    ("Clock.Clock", clock);
    ("Timer.Timer", timer);
    ("Env.Env", env);
    ("Net.Net", net);
    ("Fetch.Fetch", fetch);
    ("Files.Files", files);
    ("Dirs.Dirs", dirs);
    ("Blobs.Blobs", blobs);
    ("Process.Process", process);
    ("Stdin.Stdin", standard_input);
    ("Stdout.Stdout", standard_output);
    ("Stderr.Stderr", standard_error);
  ]
