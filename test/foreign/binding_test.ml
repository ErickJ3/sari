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

let grants = Foreign.grants ~adapters:[ "files.c"; "http.c"; "math.c" ]

let schema bindings source =
  Foreign.schema ~grants:(grants bindings) (private_source source).modules

let expect_failure expected f =
  match f () with
  | exception Failure message when message = expected -> ()
  | exception Failure message ->
      failwith (Printf.sprintf "expected %s, got %s" expected message)
  | _ -> failwith ("expected " ^ expected)

let expect_schema_error expected bindings source =
  expect_failure expected (fun () -> schema bindings source)

let () =
  let read =
    {|foreign capability FileIO
  read : Text -> Bytes = "sr_host_read"
|}
  in
  let read_grant =
    "files.c <host>.Fixture.FileIO sr_host_read : Text -> Bytes"
  in
  let pure = "math.c trusted_pure sqrt : Float -> Float\n" in
  expect_schema_error "sr_host_read is not approved for <host>.Fixture.FileIO"
    "" read;
  expect_schema_error
    "sr_host_gone is approved for <host>.Fixture.FileIO but nothing declares it"
    (read_grant ^ "\nfiles.c <host>.Fixture.FileIO sr_host_gone : () -> Int")
    read;
  expect_schema_error "sr_host_read is not approved for trusted_pure" read_grant
    (read ^ {|foreign trusted_pure peek : Text -> Bytes = "sr_host_read"|});
  expect_schema_error "incompatible bindings for sr_host_read"
    (read_grant ^ "\nfiles.c <host>.Fixture.LogIO sr_host_read : Bytes -> ()")
    (read ^ {|foreign capability LogIO
  write : Bytes -> () = "sr_host_read"|});
  expect_schema_error "sr_host_read must have type Text -> Text"
    "files.c <host>.Fixture.FileIO sr_host_read : Text -> Text" read;
  expect_failure
    "bindings line 2: expected adapter, owner, symbol, ':' and type" (fun () ->
      grants "# comment\nmath.c sqrt : Float -> Float");
  expect_failure "bindings: unknown adapter nope.c" (fun () ->
      grants "nope.c trusted_pure sqrt : Float -> Float");
  expect_failure "bindings: sqrt is listed twice" (fun () ->
      grants
        "math.c trusted_pure sqrt : Float -> Float\n\
         math.c trusted_pure sqrt : Float -> Float");
  expect
    "foreign argument 1 of f has type List Text: this type cannot cross the C \
     boundary"
    (private_source {|foreign trusted_pure f : List Text -> Int = "sr_host_f"|});
  let cases n =
    let variants =
      List.init n (Printf.sprintf "Case%d") |> String.concat " | "
    in
    private_source
      (Printf.sprintf
         {|type Outcome = %s
foreign capability Raw
  f : Int -> Outcome = "sr_host_f"
|}
         variants)
  in
  expect_all [] (cases 256);
  expect
    "foreign result of f has type Outcome: this type cannot cross the C \
     boundary"
    (cases 257);
  expect "signature of sqrt has no equations"
    (private_source "sqrt : Float -> Float");
  expect_schema_error "sqrt must have type Float -> Float" pure
    {|foreign trusted_pure sqrt : Int -> Int = "sqrt"|};
  expect_schema_error "getenv is not approved for trusted_pure" pure
    {|foreign trusted_pure env : Text -> Text = "getenv"|};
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
  let public_result declaration result =
    let source =
      Printf.sprintf
        {|foreign trusted_pure sqrt : Float -> Float = "sqrt"

%s

foreign trusted_pure f : Int -> %s = "sr_host_f"
|}
        declaration result
    in
    expect
      (Printf.sprintf
         "foreign result of f has type %s: this type cannot cross the C \
          boundary"
         result)
      (std_program source)
  in
  public_result "type Point =\n  x : Int" "Point";
  public_result "type Failure = Absent | Other Text" "Result Int Failure";
  expect "foreign declarations are only allowed in the bundled standard library"
    (Program.program "app.sari"
       {|foreign trusted_pure sqrt : Float -> Float = "sqrt"|});
  expect "foreign sqrt needs a capability or the trusted_pure marker"
    (private_source {|foreign sqrt : Float -> Float = "sqrt"|});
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
      ( "Int -> List (List Int)",
        "foreign result of f has type List (List Int): this type cannot cross \
         the C boundary" );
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
  List.iter
    (fun (declarations, signature, error) ->
      expect_all
        (Option.to_list
           (Option.map
              (fun error -> "foreign " ^ error ^ " cannot cross the C boundary")
              error))
        (private_source
           (declarations ^ "\nforeign capability Raw\n  f : " ^ signature
          ^ " = \"sr_host_f\"")))
    [
      ( "type Point =\n  x : Point",
        "Point -> Int",
        Some "argument 1 of f has type Point: field x of Point" );
      ( "type Point =\n  x : List Bytes",
        "Point -> Int",
        Some "argument 1 of f has type Point: field x of Point" );
      ( "type Point =\n  x : Maybe Float",
        "Point -> Int",
        Some "argument 1 of f has type Point: field x of Point" );
      ( "type Point =\n  x : Int -> Int",
        "Point -> Int",
        Some "argument 1 of f has type Point: field x of Point" );
      ( "type Point =\n  x : Process.Command",
        "Point -> Int",
        Some "argument 1 of f has type Point: field x of Point" );
      ( "type Inner =\n  n : Int\ntype Point =\n  i : Maybe Inner",
        "Point -> Int",
        Some "argument 1 of f has type Point: field i of Point" );
      ( "type Inner =\n  n : Int\ntype Point =\n  i : List Inner",
        "Point -> Int",
        Some "argument 1 of f has type Point: field i of Point" );
      ( "type K = A | B Int\ntype Point =\n  k : List K",
        "Point -> Int",
        Some "argument 1 of f has type Point: field k of Point" );
      ( "type K = A (Maybe Int)\ntype Point =\n  k : K",
        "Point -> Int",
        Some "argument 1 of f has type Point: field k.A of Point" );
      ( "type K = A (List Text)\ntype Point =\n  k : K",
        "Point -> Int",
        Some "argument 1 of f has type Point: field k.A of Point" );
      ( "type Box a =\n  v : a\ntype Point =\n  b : Box Int",
        "Point -> Int",
        Some "argument 1 of f has type Point: field b of Point" );
      ( "type Node =\n  next : Link\ntype Link = End | More Node",
        "Node -> Int",
        Some "argument 1 of f has type Node: field next.More of Node" );
      ( "type Node =\n  next : Link\ntype Link = End | More Node",
        "Int -> Node",
        Some "result of f has type Node: field next.More of Node" );
      ( "type Out =\n  m : Maybe Int",
        "Int -> Out",
        Some "result of f has type Out: field m of Out" );
      ( "type Out =\n  names : List Text\ntype Why = Gone",
        "Int -> Result Out Why",
        Some "result of f has type Result Out Why: field names of Out" );
      ( "type Variables =\n\
        \  names : List Text\n\
        \  value : Maybe Float\n\
         type Env = Inherit | Only Variables\n\
         type Command =\n\
        \  program : Text\n\
        \  env : Env",
        "Command -> Int",
        Some "argument 1 of f has type Command: field env.Only.value of Command"
      );
      ( "type My_point =\n  x : Int",
        "My_point -> Int",
        Some "argument 1 of f has type My_point: this type" );
      ( "type My_inner =\n  x : Int\ntype Point =\n  i : My_inner",
        "Point -> Int",
        Some "argument 1 of f has type Point: field i of Point" );
      ( "type Inner =\n  n : Int\ntype Point =\n  a : Inner\n  b : Inner",
        "Point -> Point",
        None );
    ];
  let depth = 40 in
  let chain =
    String.concat "\n"
      (List.init depth (fun i ->
           Printf.sprintf "type T%d =\n  a : T%d\n  b : T%d\n  c : Maybe Text" i
             (i + 1) (i + 1)))
    ^ Printf.sprintf "\ntype T%d =\n  x : Int" depth
  in
  expect_all []
    (private_source
       (chain ^ {|
foreign capability Raw
  f : T0 -> Int = "sr_host_f"|}));
  expect
    (Printf.sprintf
       "foreign argument 1 of f has type T0: field a.a.a.a.x of T0 cannot \
        cross the C boundary")
    (private_source
       (String.concat "\n"
          (List.init 4 (fun i ->
               Printf.sprintf "type T%d =\n  a : T%d\n  b : T%d" i (i + 1)
                 (i + 1)))
       ^ {|
type T4 =
  x : Float -> Float
foreign capability Raw
  f : T0 -> Int = "sr_host_f"|}
       ));
  expect
    "foreign argument 1 of f has type Point: this type cannot cross the C \
     boundary"
    (private_source
       {|type Point =
  x : Int
foreign trusted_pure f : Point -> Int = "sr_host_f"|});
  List.iter
    (fun (type_, error) ->
      expect_all error
        (private_source
           (Printf.sprintf
              {|type Why = Gone | Code Int | Two Int Int | Nested (Maybe Int)
type Item =
  body : Bytes
type Fine = Absent | Other Text | Got Item
foreign capability Raw
  f : %s = "sr_host_f"
|}
              type_)))
    [
      ("Int -> Result Bytes Fine", []);
      ("Int -> Result (List Bytes) Fine", []);
      ("Int -> List Float", []);
      ("Int -> List Bool", []);
      ("Int -> Result (Int, Bytes) Fine", []);
      ( "Int -> List ()",
        [
          "foreign result of f has type List (): this type cannot cross the C \
           boundary";
        ] );
      ( "Int -> (Text, List Int)",
        [
          "foreign result of f has type (Text, List Int): this type cannot \
           cross the C boundary";
        ] );
      ("Int -> Result () Fine", []);
      ( "Int -> Result Int Why",
        [
          "foreign result of f has type Result Int Why: case Two of Why cannot \
           cross the C boundary";
        ] );
      ( "Int -> Result Int Text",
        [
          "foreign result of f has type Result Int Text: this type cannot \
           cross the C boundary";
        ] );
      ( "Int -> Result Int Files.Problem",
        [
          "foreign result of f has type Result Int Problem: this type cannot \
           cross the C boundary";
        ] );
      ( "Int -> Result (Maybe Int) Fine",
        [
          "foreign result of f has type Result (Maybe Int) Fine: this type \
           cannot cross the C boundary";
        ] );
      ("Int -> Fine", []);
      ("List Text -> List Fine", []);
      ("List Text -> List Item", []);
      ( "Int -> List Why",
        [
          "foreign result of f has type List Why: case Two of Why cannot cross \
           the C boundary";
        ] );
      ( "List Fine -> Int",
        [
          "foreign argument 1 of f has type List Fine: this type cannot cross \
           the C boundary";
        ] );
      ( "Result Int Fine -> Int",
        [
          "foreign argument 1 of f has type Result Int Fine: this type cannot \
           cross the C boundary";
        ] );
    ];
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

let () =
  let raw = {|foreign capability TimeIO
  now : () -> Int = "sr_host_now"
|} in
  let entries source = Foreign.entries (private_source source).modules in
  let expect_entries_error expected source =
    match entries source with
    | exception Failure message when message = expected -> ()
    | _ -> failwith ("expected " ^ expected)
  in
  let literal name =
    Printf.sprintf
      "%s : TimeIO => () -> Clock\n\
       %s () =\n\
      \  Clock where\n\
      \    now () = Clock.Duration (TimeIO.now ())\n"
      name name
  in
  (match entries (raw ^ literal "clock") with
  | [ { capability = "Clock.Clock"; provider = "Fixture"; function_; raw } ]
    when function_ = "<host>.Fixture.clock" && raw = "<host>.Fixture.TimeIO" ->
      ()
  | _ -> failwith "expected the entry of Clock.Clock");
  expect_entries_error "provider for Clock.Clock must be a handler literal"
    (raw
   ^ "clock : TimeIO => () -> Clock\nclock () = Clock.fixed (TimeIO.now ())\n");
  (* A function of type () -> C without the provider's foreign capability
     is an ordinary helper, not an entry. *)
  let helpers =
    "fake : () -> Clock\nfake () = Clock.fixed 0\n"
    ^ "use_raw : TimeIO => () -> Int\nuse_raw () = TimeIO.now ()\n"
  in
  (match entries (raw ^ literal "clock" ^ helpers) with
  | [ { function_; _ } ] when function_ = "<host>.Fixture.clock" -> ()
  | _ -> failwith "expected only clock as an entry");
  if entries (raw ^ helpers) <> [] then failwith "expected no entry";
  expect_entries_error "two providers for Clock.Clock"
    (raw ^ literal "clock" ^ literal "wall")

(* Two providers whose operations share one adapter file: the interpreter
   includes it once, and a native build includes it for either provider. *)
let () =
  let checked =
    Program.providers
      [
        Loader.Provider
          ( "Web",
            "foreign capability WebIO\n  get : Int -> Int = \"sr_host_get\"\n"
          );
        Loader.Provider
          ( "Feed",
            "foreign capability FeedIO\n\
            \  get_all : Int -> Int = \"sr_host_get_all\"\n" );
      ]
  in
  let bindings =
    Foreign.schema
      ~grants:
        (grants
           "http.c <host>.Web.WebIO sr_host_get : Int -> Int\n\
            http.c <host>.Feed.FeedIO sr_host_get_all : Int -> Int")
      checked.modules
  in
  let stubs = Foreign.interp_stubs bindings in
  let includes =
    List.filter
      (fun line -> String.starts_with ~prefix:"#include \"" line)
      (String.split_on_char '\n' stubs)
  in
  if includes <> [ "#include \"http.c\"" ] then
    failwith
      ("expected one include of http.c, got " ^ String.concat ", " includes);
  let adapters =
    [
      (Foreign_binding.Trusted_pure, "math.c");
      (Operation "<host>.Web.WebIO", "http.c");
      (Operation "<host>.Feed.FeedIO", "http.c");
    ]
  in
  List.iter
    (fun (raw, expected) ->
      if Foreign.native_adapters adapters ~raw <> expected then
        failwith ("unexpected adapters for " ^ String.concat ", " raw))
    [
      ([], [ "math.c" ]);
      ([ "<host>.Web.WebIO" ], [ "http.c"; "math.c" ]);
      ([ "<host>.Feed.FeedIO" ], [ "http.c"; "math.c" ]);
      ([ "<host>.Web.WebIO"; "<host>.Feed.FeedIO" ], [ "http.c"; "math.c" ]);
    ]

let () =
  let source =
    {|type Ab = X | Y
type AB = Z
foreign capability Raw
  f : Int -> Ab = "sr_host_f"
  g : Int -> AB = "sr_host_g"|}
  in
  let bindings =
    schema
      "files.c <host>.Fixture.Raw sr_host_f : Int -> Ab\n\
       files.c <host>.Fixture.Raw sr_host_g : Int -> AB"
      source
  in
  expect_failure "Ab and AB have the same C name sr_fixture__ab" (fun () ->
      Foreign.types (List.map (fun (b : Foreign.binding) -> b.binding) bindings))
