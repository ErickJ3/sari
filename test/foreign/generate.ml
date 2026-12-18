let () =
  Foreign.generate ~adapters:[ "files.c"; "math.c" ] ~bindings:Fixture.bindings
    Fixture.providers
