let failures = ref 0

let fail name details =
  incr failures;
  Printf.eprintf "FAIL %s\n%s\n" name details

let located_errors source =
  let _, errors = Parser.parse ~path:"test.voxi" source in
  List.map
    (fun { Diagnostic.span = { start; _ }; message; _ } ->
      let line, column = Span.line_and_column source start in
      Printf.sprintf "%d:%d: %s" line column message)
    errors

let check_errors name source expected =
  let actual = located_errors source in
  if actual <> expected then
    fail name
      (Printf.sprintf "  expected: %s\n  actual:   %s"
         (String.concat " | " expected)
         (String.concat " | " actual))

let () =
  List.iter
    (fun (name, source, expected) -> check_errors name source [ expected ])
    [
      ("an empty file", "", "1:1: expected a declaration, found end of file");
      ( "a file with only use lines",
        "use Net\n",
        "2:1: expected a declaration, found end of file" );
      ( "an equation without a body",
        "main =\n",
        "1:7: expected an expression, found end of file" );
      ( "an equation without =",
        "f x 1\n",
        "1:6: expected '=', found end of file" );
      ("unary minus", "f x = -x\n", "1:7: there is no unary minus, write 0 - x");
      ( "chained comparison",
        "f x = x == 1 == 2\n",
        "1:14: comparisons do not chain" );
      ("an unknown escape", "f = \"a\\qb\"\n", "1:7: unknown escape '\\q'");
      ( "an unclosed interpolation",
        "f = \"a {x\"\n",
        "1:8: interpolation is missing its closing '}'" );
      ( "an error inside an interpolation points into the file",
        "f = \"a {x +} b\"\n",
        "1:12: expected an expression, found '}'" );
      ( "text inside an interpolation",
        "f = \"{g \\\"x\\\"}\"\n",
        "1:10: an interpolated expression cannot contain text" );
      ( "an interpolated text pattern",
        "f x =\n  when x is\n    \"{y}\" -> 1\n    _ -> 2\n",
        "3:7: a text pattern cannot interpolate" );
      ( "an interpolated test name",
        "test \"t {x}\" = True\n",
        "1:10: a test name cannot interpolate" );
      ( "a block ending in a binding",
        "f =\n  x = 1\n",
        "2:3: a block must end with an expression" );
      ( "a block ending in a with statement",
        "f =\n  with h\n",
        "2:3: a block must end with an expression" );
      ( "a field access is not a pattern",
        "f =\n  x.y = 1\n  x\n",
        "2:3: this expression is not a pattern" );
      ( "a context without =>",
        "f : Net, Clock -> Int\n",
        "1:16: expected '=>' after the context, found '->'" );
      ( "a use after a declaration",
        "f = 1\nuse Net\n",
        "2:1: a use must come before every declaration" );
      ( "a class equation before any signature",
        "class C a\n  m x = 1\n",
        "2:3: an equation in a class must follow a signature" );
      ("a stray symbol", ") = 1\n", "1:1: expected a declaration, found ')'");
      ( "a dot without a name",
        "f = x.1\n",
        "1:7: expected a field or member name after '.', found '1'" );
      ( "variants in an indented block",
        "type T =\n  Alive Int\n",
        "2:3: expected a field name, found 'Alive'" );
      ("_ as an equation name", "_ x = 1\n", "1:1: '_' can only be a pattern");
      ("_ as a value", "g = _\n", "1:5: '_' can only be a pattern");
      ( "_ as a local equation name",
        "f =\n  _ x = 1\n  x\n",
        "2:3: '_' can only be a pattern" );
      ( "a list tail without a head",
        "f [| xs] = xs\n",
        "1:4: expected a pattern, found '|'" );
      ( "an item after a list tail",
        "f = [x | xs, y]\n",
        "1:12: expected ']', found ','" );
      ( "a second list tail",
        "f = [x | xs | ys]\n",
        "1:13: expected ']', found '|'" );
      ( "a statement followed by more tokens",
        "f =\n  g x : Int\n  x\n",
        "2:7: expected end of line, found ':'" );
    ];

  check_errors "a block ending in a binding after a broken interpolation"
    "f =\n  y = \"{1 +}\"\n  z = 2\n"
    [
      "2:12: expected an expression, found '}'";
      "3:3: a block must end with an expression";
    ];

  check_errors "a block ending in a with statement after a bad escape"
    "f =\n  y = \"\\q\"\n  with h\n"
    [ "2:8: unknown escape '\\q'"; "3:3: a block must end with an expression" ];

  check_errors "a block ending in a binding after a dropped statement"
    "f =\n  g (1 +)\n  z = 2\n"
    [
      "2:9: expected an expression, found ')'";
      "3:3: a block must end with an expression";
    ];

  check_errors "a use after a broken declaration" "f = )\nuse Net\ng = 1\n"
    [
      "1:5: expected an expression, found ')'";
      "2:1: a use must come before every declaration";
    ];

  check_errors "every mistake in a file is reported"
    "use Net\n\n\
     type T = A |\n\n\
     f : Int ->\n\
     f x =\n\
    \  y = 1 +\n\
    \  y\n\n\
     g x = x == 1 == 2\n\
     h = \"{1 +}\"\n\
     main =\n\
    \  a.b = 2\n\
    \  a\n\
     k = -a\n"
    [
      "3:13: expected a variant, found end of line";
      "5:11: expected a type, found end of line";
      "7:10: expected an expression, found end of line";
      "10:14: comparisons do not chain";
      "11:10: expected an expression, found '}'";
      "13:3: this expression is not a pattern";
      "15:5: there is no unary minus, write 0 - x";
    ];

  (match Parser.parse ~path:"test.voxi" "x = \"ab {name}\"\n" with
  | { declarations = [ { value = Equation equation; _ } ]; _ }, [] -> (
      match equation.value.body.value with
      | Text [ Literal literal; Interpolation interpolated ]
        when literal.value = "ab "
             && literal.span = { start = 5; stop = 8 }
             && interpolated.span = { start = 9; stop = 13 } ->
          ()
      | _ -> fail "interpolation spans point into the file" "")
  | _ -> fail "interpolation spans point into the file" "unexpected tree");

  Sys.readdir "../../examples"
  |> Array.iter (fun name ->
      if Filename.check_suffix name ".voxi" then
        let source =
          In_channel.with_open_bin
            (Filename.concat "../../examples" name)
            In_channel.input_all
        in
        match located_errors source with
        | [] -> ()
        | errors ->
            fail
              ("examples/" ^ name ^ " parses")
              ("  " ^ String.concat "\n  " errors));

  if !failures > 0 then exit 1
