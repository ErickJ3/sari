let () =
  match Sys.argv with
  | [| _; "native" |] ->
      let bindings =
        (Program.providers Fixture.providers).modules
        |> List.concat_map (fun (m : Typed.module_) -> m.foreign)
      in
      print_string
        (Foreign.types bindings ^ "#include \"shapes.c\"\n"
        ^ Wrapper.definitions bindings)
  | _ ->
      Foreign.generate ~adapters:[ "shapes.c" ] ~bindings:Fixture.bindings
        Fixture.providers
