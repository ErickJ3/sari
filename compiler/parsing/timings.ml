let enabled = Option.is_some (Sys.getenv_opt "SARI_TIMINGS")

type phase = { name : string; mutable seconds : float; mutable calls : int }

let started = Unix.gettimeofday ()
let phases = ref []

let add name seconds =
  match List.find_opt (fun phase -> phase.name = name) !phases with
  | Some phase ->
      phase.seconds <- phase.seconds +. seconds;
      phase.calls <- phase.calls + 1
  | None -> phases := { name; seconds; calls = 1 } :: !phases

let timed name f =
  let start = Unix.gettimeofday () in
  let result = f () in
  let seconds = Unix.gettimeofday () -. start in
  add name seconds;
  (result, seconds)

let measure name f = if enabled then fst (timed name f) else f ()

let print_each name seconds detail =
  if enabled then Printf.eprintf "timing %s %.4f s %s\n%!" name seconds detail

let measure_each name detail f =
  if not enabled then f ()
  else
    let result, seconds = timed name f in
    print_each name seconds detail;
    result

let report () =
  List.iter
    (fun { name; seconds; calls } ->
      Printf.eprintf "timing %s %.4f s %d call%s\n" name seconds calls
        (if calls = 1 then "" else "s"))
    (List.rev !phases);
  Printf.eprintf "timing total %.4f s\n" (Unix.gettimeofday () -. started);
  Printf.eprintf "timing peak-heap %.1f MiB\n%!"
    (float_of_int ((Gc.quick_stat ()).top_heap_words * (Sys.word_size / 8))
    /. 1048576.)

let () = if enabled then at_exit report
