let () =
  let source = In_channel.with_open_bin "dirs.sari" In_channel.input_all in
  let program = Program.program "dirs.sari" source in
  let modules =
    Bootstrap.with_providers
      ~main:[ "Dirs.Dirs"; "Console.Console" ]
      program.modules
  in
  exit (Eval.run_main modules [ "1"; "large" ])
