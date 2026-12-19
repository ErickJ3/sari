open Value

external blocks : unit -> int = "sari_test_blocks"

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
  (match call "find" [ Bytes "\xff" ] with
  | exception Failure message ->
      assert (message = "sr_host_find returned invalid UTF-8")
  | _ -> assert false);
  (* Results and the cases of Outcome without a loaded Prelude. *)
  (ok := fun value -> Tuple [ Text "Ok"; value ]);
  (err := fun value -> Tuple [ Text "Err"; value ]);
  List.iteri
    (fun tag (case, arity) ->
      let constructor = "<host>.Shapes." ^ case in
      Hashtbl.replace constructors constructor
        { constructor; tag; arity; fields = [] })
    [ ("Gone", 0); ("Code", 1); ("Note", 1); ("Blob", 1) ];
  let outcome case arguments =
    match std ("<host>.Shapes." ^ case) (List.length arguments) arguments with
    | Data { name; tag; arguments; _ } -> (name, tag, arguments)
    | _ -> assert false
  in
  let fetch key =
    match call "fetch" [ Bytes key ] with
    | Tuple [ Text "Err"; Data { name; tag; arguments; _ } ] ->
        Error (name, tag, arguments)
    | Tuple [ Text "Ok"; value ] -> Ok value
    | _ -> assert false
  in
  let before = blocks () in
  assert (fetch "ok" = Ok (Text "fine"));
  assert (fetch "gone" = Error (outcome "Gone" []));
  assert (fetch "code" = Error (outcome "Code" [ Int Int64.min_int ]));
  assert (fetch "note" = Error (outcome "Note" [ Text "why" ]));
  assert (fetch "blob" = Error (outcome "Blob" [ Bytes "a\xff" ]));
  List.iter
    (fun (key, expected) ->
      match fetch key with
      | exception Failure message -> assert (message = expected)
      | _ -> assert false)
    [
      ("bad", "sr_host_fetch returned invalid UTF-8");
      ("badnote", "sr_host_fetch returned invalid UTF-8");
      ("tag", "a foreign function returned an invalid tag");
      ("case", "a foreign function returned an invalid tag");
    ];
  (match fetch "oom" with exception Out_of_memory -> () | _ -> assert false);
  assert (blocks () = before)
