let () =
  Foreign.generate
    ~grants:
      [
        (("<host>.Time.TimeIO", "sr_host_wall_ms"), "Time");
        (("<host>.Time.TimeIO", "sr_host_monotonic_ms"), "Time");
        (("<host>.Time.TimeIO", "sr_host_sleep_ms"), "Time");
      ]
    (List.map (fun (name, _) -> Loader.Std name) Std_modules.modules
    @ Providers.providers)
