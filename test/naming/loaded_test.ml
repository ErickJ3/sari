let loaded source =
  Resolve.program [ ("main.voxi", source) ]
  |> List.map (fun (env : Resolve.env) -> env.module_.name)
  |> List.sort compare

let expect source modules =
  let found = loaded source in
  if found <> List.sort compare modules then begin
    Printf.eprintf "FAIL %S loads %s, expected %s\n" source
      (String.concat ", " found)
      (String.concat ", " modules);
    exit 1
  end

let () =
  expect
    "type Report =\n\
    \  status : Int\n\n\
     total : Report -> List Text -> Maybe Int\n\
     total report _ = Just report.status\n"
    [ "main"; "Prelude" ];
  expect "parsed : Maybe Int\nparsed = Text.Parse.int \"1\"\n"
    [ "main"; "Prelude"; "Text.Parse" ];
  expect "wait : Timer => () -> ()\nwait () = ()\n"
    [ "main"; "Prelude"; "Timer"; "Clock" ];
  expect
    "capability Clock\n\
    \  now : () -> Int\n\n\
     span : Clock.Duration -> Int\n\
     span _ = 0\n"
    [ "main"; "Prelude" ];
  expect "use Net\n\nanswer : Net => Int\nanswer = 1\n"
    [ "main"; "Prelude"; "Net" ]
