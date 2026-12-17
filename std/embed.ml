(* Prints an OCaml module that maps each standard module name to its source:
   ../std/Text/Parse.voxi becomes "Text.Parse". *)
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
  print_endline "let modules = [";
  Array.iteri
    (fun index path ->
      if index > 0 then
        Printf.printf "  (%S, %S);\n" (module_name path)
          (In_channel.with_open_bin path In_channel.input_all))
    Sys.argv;
  print_endline "]"
