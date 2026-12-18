(* Every module of the standard library is loaded, so every primitive,
   primitive method and capability it declares must have an implementation,
   in the interpreter and in the native backend. *)
let () =
  let imports =
    List.filter_map
      (fun (name, _) -> if name = "Prelude" then None else Some name)
      Std_modules.modules
  in
  let source =
    "use " ^ String.concat ", " imports ^ "\n\nanswer : Int\nanswer = 1\n"
  in
  let modules = (Program.program "all.sari" source).modules in
  let report backend missing =
    List.iter
      (Printf.eprintf "FAIL no %s implementation for %s\n" backend)
      missing
  in
  let interpreted = Eval.missing modules and native = Lower.missing modules in
  report "interpreter" interpreted;
  report "native" native;
  if interpreted <> [] || native <> [] then exit 1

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
  if Eval.run_main modules [] <> 0 then failwith "Process.Discard"
