let () =
  Array.iteri
    (fun index path ->
      if index > 0 then
        Printf.printf "let %s = %S\n"
          (String.map (function '.' -> '_' | c -> c) (Filename.basename path))
          (In_channel.with_open_bin path In_channel.input_all))
    Sys.argv
