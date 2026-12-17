open Voxi

(* Every module of the standard library is loaded, so every primitive,
   primitive method and capability it declares must have an implementation. *)
let () =
  let imports =
    List.filter_map
      (fun (name, _) -> if name = "Prelude" then None else Some name)
      Std_modules.modules
  in
  let source =
    "use " ^ String.concat ", " imports ^ "\n\nanswer : Int\nanswer = 1\n"
  in
  match Interp.missing (Infer.program "all.voxi" source).modules with
  | [] -> ()
  | missing ->
      List.iter (Printf.eprintf "FAIL no implementation for %s\n") missing;
      exit 1
