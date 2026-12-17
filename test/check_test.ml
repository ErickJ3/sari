open Voxi

let () =
  let failures = ref 0 in
  Sys.readdir "../examples"
  |> Array.iter (fun name ->
      if Filename.check_suffix name ".voxi" then
        let path = Filename.concat "../examples" name in
        Check.program path (In_channel.with_open_bin path In_channel.input_all)
        |> List.iter (fun (file, source, errors) ->
            List.iter
              (fun ({ Span.start; _ }, message) ->
                let line, column = Span.line_and_column source start in
                incr failures;
                Printf.eprintf "FAIL examples/%s: %s:%d:%d: %s\n" name file line
                  column message)
              errors));
  if !failures > 0 then exit 1
