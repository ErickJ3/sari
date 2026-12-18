open Value

let call name arguments =
  match
    List.assoc ("<host>.Shapes.ShapesIO." ^ name) Shapes_table.functions
  with
  | Function (_, f) -> (
      match f arguments with Done value -> value | Call _ -> assert false)
  | _ -> assert false

let () =
  (match List.assoc "<host>.Shapes.zeros" Shapes_table.functions with
  | Function (_, f) ->
      assert (f [ Text "a\000b"; Bytes "\000\000c" ] = Done (Int 3L))
  | _ -> assert false);
  (* Maybe values without a loaded Prelude. *)
  (just := fun value -> List [ value ]);
  nothing := List [];
  assert (call "join" [ Text "ab"; Bytes "c\000d" ] = Bytes "abc\000d");
  assert (call "join" [ Text ""; Bytes "" ] = Bytes "");
  assert (call "find" [ Bytes "é" ] = List [ Text "é" ]);
  assert (call "find" [ Bytes "" ] = List [ Text "" ]);
  assert (call "find" [ Bytes "none" ] = List []);
  (match call "find" [ Bytes "oom" ] with
  | exception Out_of_memory -> ()
  | _ -> assert false);
  match call "find" [ Bytes "\xff" ] with
  | exception Failure message ->
      assert (message = "sr_host_find returned invalid UTF-8")
  | _ -> assert false
