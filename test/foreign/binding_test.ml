let expect_all expected (program : Program.result) =
  let messages =
    List.concat_map
      (fun (_, _, errors) ->
        List.map (fun (d : Diagnostic.t) -> d.message) errors)
      program.files
  in
  if messages <> expected then
    failwith
      (Printf.sprintf "expected [%s], got [%s]"
         (String.concat "; " expected)
         (String.concat "; " messages))

let expect expected = expect_all [ expected ]

let private_source source =
  Program.providers [ Loader.Provider ("Fixture", source) ]

let expect_schema_error expected grants source =
  let checked = private_source source in
  match Foreign.schema ~grants checked.modules with
  | exception Failure message when message = expected -> ()
  | _ -> failwith ("expected " ^ expected)

let () =
  let read =
    {|foreign capability FileIO
  read : Text -> Bytes = "sr_host_read"
|}
  in
  expect_schema_error "sr_host_read is not approved for <host>.Fixture.FileIO"
    [] read;
  expect_schema_error "incompatible bindings for sr_host_read"
    [ (("<host>.Fixture.FileIO", "sr_host_read"), "Files") ]
    (read ^ {|  write : Bytes -> () = "sr_host_read"|});
  expect "signature of sqrt has no equations"
    (private_source "sqrt : Float -> Float");
  expect "sqrt must have type Float -> Float"
    (private_source {|foreign trusted_pure sqrt : Int -> Int = "sqrt"|});
  expect "sr_host_is_nan must have type Float -> Bool"
    (private_source
       {|foreign trusted_pure is_nan : Float -> Float = "sr_host_is_nan"|});
  expect "sr_host_round must have type Float -> Maybe Int"
    (private_source
       {|foreign trusted_pure round : Int -> Maybe Int = "sr_host_round"|});
  expect
    "foreign argument 1 of f has type Bytes: this type cannot cross the C \
     boundary"
    (private_source
       {|type Bytes = Forged
foreign capability Raw
  f : Bytes -> Int = "sr_host_f"|});
  let std = ("Lib", read) :: Std_modules.modules in
  expect "foreign capability FileIO is only allowed in a private provider"
    (Program.program ~std "app.sari"
       "use Lib\nf : Lib.FileIO -> Lib.FileIO\nf x = x\n");
  let std_program source =
    Program.program
      ~std:(("Lib", source) :: Std_modules.modules)
      "app.sari" "use Lib\nroot : Float -> Float\nroot = Lib.sqrt\n"
  in
  expect_all []
    (std_program {|foreign trusted_pure sqrt : Float -> Float = "sqrt"|});
  expect "getenv is not approved for trusted_pure"
    (std_program {|foreign trusted_pure sqrt : Float -> Float = "getenv"|});
  expect "foreign declarations are only allowed in the bundled standard library"
    (Program.program "app.sari"
       {|foreign trusted_pure sqrt : Float -> Float = "sqrt"|});
  expect "foreign sqrt needs a capability or the trusted_pure marker"
    (private_source {|foreign sqrt : Float -> Float = "sqrt"|});
  expect "getenv is not approved for trusted_pure"
    (private_source {|foreign trusted_pure env : Text -> Text = "getenv"|});
  expect "FileIO.read needs capability FileIO, which is not in scope"
    (private_source (read ^ "load : Text -> Bytes\nload = FileIO.read\n"));
  expect
    "foreign argument 2 of fold has type s -> Bytes -> Step s: functions \
     cannot cross the C boundary"
    (private_source
       {|type Step s = Stop s
foreign capability FileIO
  fold : Text -> (s -> Bytes -> Step s) -> () = "sr_host_fold"|});
  List.iter
    (fun (type_, error) ->
      expect error
        (private_source
           (Printf.sprintf "foreign capability Raw\n  f : %s = \"sr_host_f\"\n"
              type_)))
    [
      ("Nope -> Int", "unknown type Nope");
      ("Int -> Maybe Nope", "unknown type Nope");
      ("Int", "foreign f needs a function type with at least one argument");
      ( "a -> ()",
        "foreign argument 1 of f has type a: this type cannot cross the C \
         boundary" );
      ( "Int -> List Int",
        "foreign result of f has type List Int: this type cannot cross the C \
         boundary" );
      ( "Int -> Maybe (List Int)",
        "foreign result of f has type Maybe (List Int): this type cannot cross \
         the C boundary" );
      ( "Int -> Maybe (Maybe Int)",
        "foreign result of f has type Maybe (Maybe Int): this type cannot \
         cross the C boundary" );
      ( "Int -> Maybe Float",
        "foreign result of f has type Maybe Float: this type cannot cross the \
         C boundary" );
      ( "Maybe Int -> Int",
        "foreign argument 1 of f has type Maybe Int: this type cannot cross \
         the C boundary" );
    ];
  expect
    "foreign argument 1 of f has type Point: this type cannot cross the C \
     boundary"
    (private_source
       {|type Point =
  x : Int
foreign capability Raw
  f : Point -> Int = "sr_host_f"|});
  expect
    "foreign argument 1 of f has type Raw: this type cannot cross the C \
     boundary"
    (private_source {|foreign capability Raw
  f : Raw -> Int = "sr_host_f"|});
  List.iter
    (fun symbol ->
      expect "expected a literal C identifier, found text"
        (private_source
           (Printf.sprintf "foreign trusted_pure sqrt : Float -> Float = \"%s\""
              symbol)))
    [ "1bad"; ""; "sr_{name}"; "s\\qrt"; "a-b" ]
