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

let () =
  let source = In_channel.with_open_bin "Shapes.sari" In_channel.input_all in
  let fixture = Program.providers [ Loader.Provider ("Shapes", source) ] in
  List.iter
    (fun (m : Typed.module_) ->
      List.iter
        (function
          | Typed.Type { constructors = declared; _ } ->
              List.iter
                (fun (c : Typed.constructor) ->
                  Hashtbl.replace constructors c.constructor c)
                declared
          | _ -> ())
        m.declarations)
    fixture.modules;
  set_prelude ();
  let make name fields =
    std ("<host>.Shapes." ^ name) (List.length fields) fields
  in
  let usage =
    make "Usage"
      (List.map
         (fun n -> Int n)
         [ Int64.min_int; 12L; -13L; Int64.max_int; 15L; 16L; 17L; 18L ])
  in
  let run key =
    let full = key <> 0 in
    let args =
      if key = 1 then List.init 10000 (fun i -> Text (string_of_int i)) else []
    in
    let bytes =
      match key with
      | 0 -> ""
      | 1 -> "a\000\xff" ^ String.make 1048573 '\000' ^ "z"
      | _ -> "a\000\xff"
    in
    let vars =
      make "Variables"
        [ List [ Text "X"; Text "Y" ]; List [ Text ""; Text "é" ] ]
    in
    let mode discard = make (if discard then "Discard" else "Capture") [] in
    let kind =
      match key with
      | 0 -> make "Int" []
      | 1 -> make "Struct" [ Bytes "s\000t" ]
      | 2 -> make "Case" [ Text "" ]
      | 7 -> make "Tag" [ Int (-9L) ]
      | 8 -> make "Default" []
      | _ -> make "Case" [ Text "case" ]
    in
    let extra = if key = 2 then "" else "m\000b" in
    let command =
      make "Command"
        [
          Text "no-spawn";
          List args;
          (if full then !just (Text (if key = 2 then "" else "dir"))
           else !nothing);
          (if full then make "Only" [ vars ] else make "Inherit" []);
          Bytes bytes;
          Int 42L;
          (if full then !just (Int (-57L)) else !nothing);
          mode full;
          mode (not full);
          usage;
          Float (-0.);
          bool full;
          (if full then !just (Bytes extra) else !nothing);
          kind;
        ]
    in
    match call "run" [ Int (Int64.of_int key); command ] with
    | result when key = 6 ->
        assert (result = !err (make "Note" [ Text "failed" ]))
    | Data { arguments = [ finished ]; _ } as result ->
        let marker = field (field finished "echo") "marker" in
        assert (Float.sign_bit (Primitives.float marker));
        let ending =
          if full then make "Signaled" [ Int (-57L) ]
          else make "Exited" [ Int 42L ]
        in
        assert (
          result
          = !ok
              (make "Finished"
                 [
                   ending;
                   Bytes bytes;
                   Bytes "err!";
                   bool full;
                   bool (not full);
                   usage;
                   make "Echo"
                     [
                       Text "no-spawn";
                       Float (-0.);
                       Bytes (if full then "just:" ^ extra else "nothing");
                       kind;
                     ];
                 ]))
    | _ -> assert false
  in
  let before = blocks () in
  List.iter
    (fun key ->
      for _ = 1 to if key = 1 then 1 else 1000 do
        run key
      done;
      assert (blocks () = before))
    [ 0; 1; 2; 6; 7; 8 ];
  List.iter
    (fun (key, expected) ->
      (match run key with
      | exception Failure message -> assert (message = expected)
      | _ -> assert false);
      assert (blocks () = before))
    [
      (3, "sr_host_run returned invalid UTF-8");
      (4, "a foreign function returned an invalid tag");
    ];
  let oom key =
    match run key with exception Out_of_memory -> () | _ -> assert false
  in
  List.iter
    (fun size ->
      Unix.putenv "FAIL_SIZE" (string_of_int size);
      oom 2;
      assert (blocks () = before))
    [ 80; 3; 4; 5; 8 ];
  Unix.putenv "FAIL_SIZE" "";
  oom 5;
  Gc.full_major ();
  Gc.full_major ();
  assert (blocks () = before)
