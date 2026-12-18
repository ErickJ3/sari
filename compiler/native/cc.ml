type failure = No_compiler of string | Compiler_failed

exception Interrupted of int

(* The handler only records the signal; the build stops at the next point
   that checks it, never in the middle of a cleanup. *)
let signaled = Atomic.make None

let check_signal () =
  Option.iter (fun signal -> raise (Interrupted signal)) (Atomic.get signaled)

let signals = [ Sys.sigint; Sys.sigterm; Sys.sighup ]

let deferring_signals f =
  let mask = Unix.sigprocmask SIG_BLOCK signals in
  let previous =
    List.map
      (fun signal ->
        let record =
          Sys.Signal_handle (fun s -> Atomic.set signaled (Some s))
        in
        let previous = Sys.signal signal record in
        (match previous with
        | Signal_ignore -> Sys.set_signal signal Signal_ignore
        | _ -> ());
        (signal, previous))
      signals
  in
  ignore (Unix.sigprocmask SIG_SETMASK mask);
  let outcome =
    match f () with
    | result -> Ok result
    | exception error -> Error (error, Printexc.get_raw_backtrace ())
  in
  List.iter (fun (signal, previous) -> Sys.set_signal signal previous) previous;
  Option.iter
    (fun signal ->
      Sys.set_signal signal Signal_default;
      Unix.kill (Unix.getpid ()) signal;
      exit 1)
    (Atomic.get signaled);
  match outcome with
  | Ok result -> result
  | Error (error, backtrace) -> Printexc.raise_with_backtrace error backtrace

(* [CC] is a shell command, as in make: [ccache cc] and quoted paths work.
   The flags voxi adds come after its words and win, because
   -ffp-contract=off is part of the semantics of Float. A debug build takes
   -O1: a third faster to compile than -O2 with the same stack frames,
   where -O0 frames are up to four times larger and overflow sooner. *)
let spawn ~debug arguments =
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
    ]
    @ arguments
  in
  check_signal ();
  (* Its own session, so that stopping it reaches what it started too: a
     wrapper that does not exec, or the compiler's cc1 and as. *)
  match Unix.fork () with
  | exception Unix.Unix_error _ -> Error (No_compiler cc)
  | 0 -> (
      try
        ignore (Unix.setsid ());
        Unix.execv "/bin/sh" (Array.of_list command)
      with _ -> Unix._exit 127)
  | pid -> Ok (pid, cc)

let outcome cc = function
  | Unix.WEXITED 0 -> Ok ()
  | WEXITED (126 | 127) -> Error (No_compiler cc)
  | _ -> Error Compiler_failed

let rec reap pid =
  match Unix.waitpid [] pid with
  | _, status -> status
  | exception Unix.Unix_error (EINTR, _, _) -> reap pid

let rec wait_for pid =
  match Unix.waitpid [] pid with
  | _, status -> status
  | exception Unix.Unix_error (EINTR, _, _) ->
      check_signal ();
      wait_for pid

(* On an exception, a signal's included, the compilers still running are
   stopped and reaped, so that none outlives the build or writes into a
   removed directory. *)
let stop pids =
  List.iter
    (fun pid ->
      try Unix.kill (-pid) Sys.sigterm
      with Unix.Unix_error _ -> (
        try Unix.kill pid Sys.sigterm with Unix.Unix_error _ -> ()))
    pids;
  List.iter (fun pid -> ignore (reap pid)) pids

let cc ~debug arguments =
  Result.bind (spawn ~debug arguments) (fun (pid, cc) ->
      match wait_for pid with
      | status -> outcome cc status
      | exception error ->
          stop [ pid ];
          raise error)

let compile ?(libraries = []) ~debug ~c_file ~output () =
  cc ~debug ([ "-o"; output; c_file; "-lm"; "-pthread" ] @ libraries)

(* Runs [start] on each of [units] with at most [jobs] compilers running at
   once. After the first failure it starts no more and waits for those
   running. *)
let in_parallel ~jobs ~start units =
  let running = Hashtbl.create (min jobs (List.length units)) in
  let rec loop pending failure =
    match pending with
    | unit :: rest when failure = None && Hashtbl.length running < jobs -> (
        match start unit with
        | Ok (pid, cc) ->
            Hashtbl.replace running pid (unit, cc, Unix.gettimeofday ());
            loop rest failure
        | Error error -> loop [] (Some error))
    | _ when Hashtbl.length running = 0 -> failure
    | _ -> (
        match Unix.wait () with
        | exception Unix.Unix_error (EINTR, _, _) ->
            check_signal ();
            loop pending failure
        | pid, status -> (
            match Hashtbl.find_opt running pid with
            | None -> loop pending failure
            | Some (unit, cc, started) ->
                Hashtbl.remove running pid;
                Timings.print_each "cc" (Unix.gettimeofday () -. started) unit;
                let failure =
                  match (failure, outcome cc status) with
                  | None, Error error -> Some error
                  | failure, _ -> failure
                in
                loop pending failure))
  in
  match loop units None with
  | None -> Ok ()
  | Some error -> Error error
  | exception error ->
      stop (List.of_seq (Hashtbl.to_seq_keys running));
      raise error

(* Compiles each C unit of [directory] to an object, [jobs] at a time, then
   links the objects. *)
let compile_units ?(libraries = []) ~debug ~jobs ~directory ~units ~output () =
  let object_of unit =
    Filename.concat directory (Filename.remove_extension unit ^ ".o")
  in
  let start unit =
    spawn ~debug
      [ "-c"; "-o"; object_of unit; Filename.concat directory unit; "-pthread" ]
  in
  Result.bind (in_parallel ~jobs ~start units) (fun () ->
      let started = Unix.gettimeofday () in
      let linked =
        cc ~debug
          ([ "-o"; output ] @ List.map object_of units @ [ "-lm"; "-pthread" ]
         @ libraries)
      in
      Timings.print_each "cc" (Unix.gettimeofday () -. started) "link";
      linked)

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
