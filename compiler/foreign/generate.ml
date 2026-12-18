let () =
  Foreign.generate ~grants:[]
    (List.map (fun (name, _) -> Loader.Std name) Std_modules.modules
    @ Providers.providers)
