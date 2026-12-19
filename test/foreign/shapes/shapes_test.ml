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
    [ ("Gone", 0); ("Code", 1); ("Note", 1); ("Blob", 1); ("Found", 1) ];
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

let () =
  let before = blocks () in
  true_ := Text "true";
  let invoke name key = call name [ Int key ] in
  assert (invoke "range" 0L = List []);
  (match invoke "range" 100000L with
  | List values ->
      assert (List.length values = 100000);
      List.iteri (fun i x -> assert (x = Int (Int64.of_int i))) values
  | _ -> assert false);
  for _ = 1 to 1000 do
    assert (
      invoke "words" 0L
      = Tuple [ Text "Ok"; List [ Text "a\000b"; Text ""; Text "é" ] ]);
    match invoke "product" 0L with
    | Tuple
        [ Int low; Float f; Text "true"; Text "hi"; Bytes "b\xff"; Int high ] ->
        assert (
          low = Int64.min_int && high = Int64.max_int && f = 0.
          && Float.sign_bit f)
    | _ -> assert false
  done;
  List.iter
    (fun name ->
      (match invoke name 1L with
      | exception Failure message ->
          assert (message = "sr_host_" ^ name ^ " returned invalid UTF-8")
      | _ -> assert false);
      match invoke name 2L with
      | exception Out_of_memory -> ()
      | _ -> assert false)
    [ "words"; "product" ];
  (match invoke "words" 3L with exception Failure _ -> () | _ -> assert false);
  (match invoke "words" 4L with
  | exception Out_of_memory -> ()
  | _ -> assert false);
  assert (blocks () = before);
  (match invoke "words" 5L with
  | exception Out_of_memory -> ()
  | _ -> assert false);
  Gc.full_major ();
  Gc.full_major ();
  assert (blocks () = before)

let () =
  let constructor = "<host>.Shapes.Entry" in
  Hashtbl.replace constructors constructor
    { constructor; tag = 0; arity = 2; fields = [] };
  let before = blocks () in
  let batch key texts = call "batch" [ Int key; List texts ] in
  assert (batch 0L [] = List []);
  let texts = [ Text "a\000b"; Text ""; Text "é" ] in
  for _ = 1 to 1000 do
    match batch 0L texts with
    | List items ->
        List.iteri
          (fun i -> function
            | Data
                {
                  tag = 4;
                  arguments = [ Data { arguments = [ Int index; text ]; _ } ];
                  _;
                } ->
                assert (index = Int64.of_int i && text = List.nth texts i)
            | _ -> assert false)
          items;
        assert (List.length items = 3)
    | _ -> assert false
  done;
  (match batch 1L texts with exception Failure _ -> () | _ -> assert false);
  (match batch 2L texts with
  | exception Out_of_memory -> ()
  | _ -> assert false);
  assert (blocks () = before);
  (match batch 5L texts with
  | exception Out_of_memory -> ()
  | _ -> assert false);
  Gc.full_major ();
  Gc.full_major ();
  assert (blocks () = before)
