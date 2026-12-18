let name path =
  String.map (function '.' -> '_' | c -> c) (Filename.basename path)

let () =
  Array.iteri
    (fun index path ->
      if index > 0 then
        Printf.printf "let %s = %S\n" (name path)
          (In_channel.with_open_bin path In_channel.input_all))
    Sys.argv;
  print_string "\nlet host = [";
  Array.iter
    (fun path ->
      if Filename.basename (Filename.dirname path) = "host" then
        Printf.printf " (%S, %s);" (Filename.basename path) (name path))
    Sys.argv;
  print_endline " ]"
