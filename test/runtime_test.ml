open Voxi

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
  let modules = (Infer.program "all.voxi" source).modules in
  let report backend missing =
    List.iter
      (Printf.eprintf "FAIL no %s implementation for %s\n" backend)
      missing
  in
  let interpreted = Interp.missing modules
  and native = Native.missing modules in
  report "interpreter" interpreted;
  report "native" native;
  if interpreted <> [] || native <> [] then exit 1
