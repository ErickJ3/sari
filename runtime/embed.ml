let name path =
  String.map (function '.' -> '_' | c -> c) (Filename.basename path)

let host path = Filename.basename (Filename.dirname path) = "host"
let read path = In_channel.with_open_bin path In_channel.input_all

let () =
  let headers, files =
    List.partition
      (fun path -> host path && Filename.extension path = ".h")
      (List.tl (Array.to_list Sys.argv))
  in
  let includes =
    List.map
      (fun path ->
        ("#include " ^ Printf.sprintf "%S" (Filename.basename path), read path))
      headers
  in
  let expand line = Option.value ~default:line (List.assoc_opt line includes) in
  List.iter
    (fun path ->
      let source = read path in
      let source =
        if host path then
          String.split_on_char '\n' source
          |> List.map expand |> String.concat "\n"
        else source
      in
      Printf.printf "let %s = %S\n" (name path) source)
    files;
  print_string "\nlet host = [";
  List.iter
    (fun path ->
      if host path then
        Printf.printf " (%S, %s);" (Filename.basename path) (name path))
    files;
  print_endline " ]"
