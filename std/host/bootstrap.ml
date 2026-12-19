let raw_capabilities handlers =
  List.filter_map
    (fun capability ->
      Option.map
        (fun (entry : Host.entry) -> entry.raw)
        (List.assoc_opt capability Host.entries))
    handlers

(* The private providers of the real handlers that main asks for, checked
   on their own against the same standard modules and appended after the
   program's, which keep their order. A main that names no capability with
   a provider loads none. The providers are checked when the compiler is
   built, so an error here is a bug of the compiler. *)
let with_providers ~main modules =
  let providers =
    List.filter_map
      (fun capability ->
        Option.map
          (fun (entry : Host.entry) -> entry.provider)
          (List.assoc_opt capability Host.entries))
      main
    |> List.sort_uniq String.compare
  in
  if providers = [] then modules
  else
    let checked =
      Program.providers
        (List.map
           (fun name -> Loader.Provider (name, List.assoc name Host.sources))
           providers)
    in
    List.iter
      (fun (path, _, errors) ->
        if errors <> [] then
          failwith ("bundled provider " ^ path ^ " has errors"))
      checked.files;
    let loaded = List.map (fun (m : Typed.module_) -> m.name) modules in
    modules
    @ List.filter
        (fun (m : Typed.module_) -> not (List.mem m.name loaded))
        checked.modules
