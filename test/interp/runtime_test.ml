let check_implementations ?native std expected =
  let imports =
    List.filter_map
      (fun (name, _) -> if name = "Prelude" then None else Some name)
      std
  in
  let source =
    "use " ^ String.concat ", " imports ^ "\n\nanswer : Int\nanswer = 1\n"
  in
  let program = Program.program ~std "all.sari" source in
  let loaded = List.map (fun (m : Typed.module_) -> m.name) program.modules in
  List.iter
    (fun (name, _) ->
      if not (List.mem name loaded) then failwith ("not loaded: " ^ name))
    std;
  List.iter
    (fun (path, _, errors) ->
      if path <> "all.sari" && errors <> [] then
        failwith ("errors checking " ^ path))
    program.files;
  let check ?(expected = expected) backend missing =
    if List.sort String.compare missing <> List.sort String.compare expected
    then
      failwith
        (Printf.sprintf "%s missing implementations: expected [%s], got [%s]"
           backend
           (String.concat ", " expected)
           (String.concat ", " missing))
  in
  check "interpreter" (Eval.missing program.modules);
  check ?expected:native "native" (Lower.missing program.modules);
  program

(* Every module of the standard library is loaded, so every primitive,
   primitive method and capability it declares must have an implementation,
   in the interpreter and in the native backend. *)
let () = ignore (check_implementations Std_modules.modules [])

let () =
  let console =
    {|capability Console
  print : Text -> ()
  flush : () -> ()

capability Input
  read : () -> Text

width : Text -> Int

foreign trusted_pure root : Float -> Float = "sqrt"

type Token = Token

instance Show Token
|}
  in
  let std =
    ("Console", console) :: List.remove_assoc "Console" Std_modules.modules
  in
  let unimplemented =
    [
      "Console.Console.flush";
      "Console.Input";
      "Console.width";
      "Prelude.Show Console.Token show";
    ]
  in
  (* The native backend wraps every pure binding when it builds a program;
     the interpreter has only the wrappers generated with it. *)
  let program =
    check_implementations ~native:unimplemented std
      ("Console.root" :: unimplemented)
  in
  let expected =
    "no interpreter implementation for foreign binding Console.root"
  in
  match Eval.run_main program.modules [] with
  | exception Failure message when message = expected -> ()
  | _ -> failwith ("expected " ^ expected)

let () =
  let source =
    {|main : Process => List Text -> Int
main _ =
  command = Process.command "sh" ["-c", "echo out; echo err >&2"]
  when Process.run (command with stdout = Process.Discard) is
    Ok f ->
      ok = Bytes.length f.stdout == 0 and Bytes.length f.stderr == 4
      if ok and f.usage.wall.millis >= 0 then 0 else 1
    Err _ -> 2
|}
  in
  let modules = (Program.program "discard.sari" source).modules in
  let modules = Bootstrap.with_providers ~main:[ "Process.Process" ] modules in
  if Eval.run_main modules [] <> 0 then failwith "Process.Discard"

(* Each standard capability with a provider has one, and every operation of
   the providers' raw capabilities has a wrapper, in both backends. *)
let () =
  let checked =
    Program.providers
      (List.map
         (fun (name, source) -> Loader.Provider (name, source))
         Host.sources)
  in
  List.iter
    (fun (path, _, errors) ->
      if errors <> [] then failwith ("errors checking " ^ path))
    checked.files;
  let check backend = function
    | [] -> ()
    | missing ->
        failwith
          (Printf.sprintf "%s missing provider implementations: %s" backend
             (String.concat ", " missing))
  in
  check "interpreter" (Eval.missing checked.modules);
  check "native" (Lower.missing checked.modules)

(* The real Timer.sleep sleeps out its whole duration when signals keep
   interrupting it. *)
let () =
  let source =
    {|main : Timer => List Text -> Int
main _ =
  started = Timer.elapsed ()
  Timer.sleep (Clock.Duration 300)
  if (Timer.elapsed () - started).millis >= 300 then 0 else 1
|}
  in
  let modules = (Program.program "sleep.sari" source).modules in
  let modules = Bootstrap.with_providers ~main:[ "Timer.Timer" ] modules in
  let signals = ref 0 in
  let tick = { Unix.it_interval = 0.02; it_value = 0.02 } in
  let stop = { Unix.it_interval = 0.; it_value = 0. } in
  let previous =
    Sys.signal Sys.sigalrm (Sys.Signal_handle (fun _ -> incr signals))
  in
  ignore (Unix.setitimer Unix.ITIMER_REAL tick);
  let status = Eval.run_main modules [] in
  ignore (Unix.setitimer Unix.ITIMER_REAL stop);
  Sys.set_signal Sys.sigalrm previous;
  if !signals = 0 then failwith "Timer.sleep: no signal interrupted it";
  if status <> 0 then failwith "Timer.sleep: an interrupted sleep ended early"
