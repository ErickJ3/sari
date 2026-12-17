open Voxi

let failures = ref 0

let expect_no_errors name ?std path source =
  Check.program ?std path source
  |> List.iter (fun (file, source, errors) ->
      List.iter
        (fun ({ Span.start; _ }, message) ->
          let line, column = Span.line_and_column source start in
          incr failures;
          Printf.eprintf "FAIL %s: %s:%d:%d: %s\n" name file line column message)
        errors)

let () =
  Sys.readdir "../examples"
  |> Array.iter (fun name ->
      if Filename.check_suffix name ".voxi" then
        let path = Filename.concat "../examples" name in
        expect_no_errors ("examples/" ^ name) path
          (In_channel.with_open_bin path In_channel.input_all));

  (* The user's Helper.voxi would be "a standard module" error, and broken,
     if the standard Lib could see it. *)
  let directory = Filename.temp_dir "voxi" "" in
  Out_channel.with_open_bin (Filename.concat directory "Helper.voxi")
    (fun channel -> output_string channel "broken\n");
  let std =
    [
      ("Prelude", List.assoc "Prelude" Std_modules.modules);
      ("Lib", "use Helper\n\nvalue : Int\nvalue = Helper.one\n");
      ("Helper", "one : Int\none = 1\n");
    ]
  in
  expect_no_errors "a use in a standard module finds standard modules only" ~std
    (Filename.concat directory "main.voxi")
    "use Lib\n\nmain : Int\nmain = Lib.value\n";

  if !failures > 0 then exit 1
