let module_name path =
  let marker = "std/" in
  let rec find index =
    if String.sub path index (String.length marker) = marker then
      index + String.length marker
    else find (index + 1)
  in
  let relative = String.sub path (find 0) (String.length path - find 0) in
  Filename.remove_extension relative
  |> String.split_on_char '/' |> String.concat "."

let () =
  let private_sources, paths =
    match List.tl (Array.to_list Sys.argv) with
    | "--providers" :: paths -> (true, paths)
    | paths -> (false, paths)
  in
  print_endline
    (if private_sources then "let providers = [" else "let modules = [");
  List.iter
    (fun path ->
      let source = In_channel.with_open_bin path In_channel.input_all in
      if private_sources then
        Printf.printf "  Loader.Provider (%S, %S);\n"
          (Filename.remove_extension (Filename.basename path))
          source
      else Printf.printf "  (%S, %S);\n" (module_name path) source)
    paths;
  print_endline "]"
