let () =
  Foreign.generate
    ~adapters:(List.map fst Runtime_source.host)
    ~bindings:Providers.bindings
    (List.map (fun (name, _) -> Loader.Std name) Std_modules.modules
    @ Providers.providers)
