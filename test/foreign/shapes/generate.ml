let () =
  match Sys.argv with
  | [| _; "native" |] ->
      (Program.providers Fixture.providers).modules
      |> List.concat_map (fun (m : Typed.module_) -> m.foreign)
      |> Wrapper.definitions |> print_string
  | _ ->
      Foreign.generate ~adapters:[ "shapes.c" ] ~bindings:Fixture.bindings
        Fixture.providers
