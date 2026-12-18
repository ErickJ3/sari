let failures = ref 0

let expect_no_errors name ?std path source =
  (Program.program ?std path source).files
  |> List.iter (fun (file, source, errors) ->
      List.iter
        (fun { Diagnostic.span = { start; _ }; message; _ } ->
          let line, column = Span.line_and_column source start in
          incr failures;
          Printf.eprintf "FAIL %s: %s:%d:%d: %s\n" name file line column message)
        errors)

(* Whether some expression of [module_] satisfies [test]. *)
let exists test (module_ : Typed.module_) =
  let rec expression (e : Typed.expression) =
    test e
    ||
    match e.kind with
    | Field (target, _) -> expression target
    | Update (target, updates) ->
        expression target || List.exists (fun (_, e) -> expression e) updates
    | Tuple items -> List.exists expression items
    | List (items, tail) -> List.exists expression (items @ Option.to_list tail)
    | Apply (callee, arguments) -> List.exists expression (callee :: arguments)
    | Try e | Not e -> expression e
    | And (l, r) | Or (l, r) | Equal (l, r) | Not_equal (l, r) | Pipe (l, r) ->
        expression l || expression r
    | Compose { left; right; _ } -> expression left || expression right
    | Compare { compare; left; right; _ } ->
        List.exists expression [ compare; left; right ]
    | If (c, t, f) -> List.exists expression [ c; t; f ]
    | When (subject, branches) ->
        expression subject || List.exists (fun (_, e) -> expression e) branches
    | Lambda (_, body) -> expression body
    | Handler { operations; _ } ->
        List.exists (fun (_, c) -> clauses c) operations
    | Block statements -> List.exists statement statements
    | Text parts ->
        List.exists (function Typed.Part e -> expression e | _ -> false) parts
    | _ -> false
  and statement = function
    | Typed.With handlers -> List.exists expression handlers
    | Binding (_, e) | Expression e -> expression e
    | Local_function (_, c) -> clauses c
  and clauses c = List.exists (fun (c : Typed.clause) -> expression c.body) c in
  List.exists
    (function
      | Typed.Function { clauses = c; _ } -> clauses c
      | Class { defaults; _ } -> List.exists (fun (_, c) -> clauses c) defaults
      | Instance { methods; _ } -> List.exists (fun (_, c) -> clauses c) methods
      | Test { body; _ } -> expression body
      | Capability _ | Type _ -> false)
    module_.declarations

let expect_typed name path test =
  let modules =
    (Program.program path (In_channel.with_open_bin path In_channel.input_all))
      .modules
  in
  if not (exists test (List.hd modules)) then (
    incr failures;
    Printf.eprintf "FAIL %s\n" name)

let () =
  Sys.readdir "../../examples"
  |> Array.iter (fun name ->
      if Filename.check_suffix name ".voxi" then
        let path = Filename.concat "../../examples" name in
        expect_no_errors ("examples/" ^ name) path
          (In_channel.with_open_bin path In_channel.input_all));

  (* The user's Helper.voxi would be "a standard module" error, and broken,
     if the standard Lib could see it. *)
  let directory = Filename.temp_dir "voxi" "" in
  Out_channel.with_open_bin (Filename.concat directory "Helper.voxi")
    (fun channel -> output_string channel "broken\n");
  let std =
    [
      ("Prelude", List.assoc "Prelude" Std_modules.modules);
      ("Lib", "use Helper\n\nvalue : Int\nvalue = Helper.one\n");
      ("Helper", "one : Int\none = 1\n");
    ]
  in
  expect_no_errors "a use in a standard module finds standard modules only" ~std
    (Filename.concat directory "main.voxi")
    "use Lib\n\nanswer : Int\nanswer = Lib.value\n";

  expect_typed "a method call on a known type names its instance"
    "../../examples/shapes.voxi" (function
    | { kind = Method { name = "label"; evidence; _ }; _ } ->
        !evidence
        = Instance { class_ = "shapes.Describe"; type_ = "shapes.Shape" }
    | _ -> false);
  expect_typed "a constraint of the signature is an implicit argument"
    "../../examples/shapes.voxi" (function
    | { kind = Method { name = "compare"; evidence; _ }; _ } ->
        !evidence = Implicit "Prelude.Ord a"
    | _ -> false);
  expect_typed "a function value receives the handlers in scope"
    "../../examples/links.voxi" (function
    | { kind = Global { name = "links.check"; evidence }; _ } ->
        List.map ( ! ) evidence = [ Implicit "Net.Net"; Implicit "Clock.Clock" ]
    | _ -> false);

  if !failures > 0 then exit 1
