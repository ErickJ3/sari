let failures = ref 0

let check name source expected_tokens expected_errors =
  let { Lexer.tokens; errors; _ } = Lexer.tokenize ~path:"test.sari" source in
  let actual_tokens =
    String.concat " " (List.map (fun (token, _) -> Token.show token) tokens)
  in
  let actual_errors =
    List.map (fun { Diagnostic.message; _ } -> message) errors
  in
  if actual_tokens <> expected_tokens || actual_errors <> expected_errors then (
    incr failures;
    Printf.eprintf "FAIL %s\n  expected: %s\n  actual:   %s\n  errors:   %s\n"
      name expected_tokens actual_tokens
      (String.concat "; " actual_errors))

let () =
  check "an indented block opens and closes"
    "check url =\n\
    \  started = Clock.now ()\n\
    \  Report url status\n\
     line report = x\n"
    "check url = INDENT started = Clock . now ( ) NEWLINE Report url status \
     DEDENT NEWLINE line report = x EOF"
    [];

  check "a line starting with an operator continues the previous one"
    "type Status\n  = Alive Int\n  | Dead Text\n"
    "type Status = Alive Int | Dead Text EOF" [];

  check "a continued pipeline does not open a block"
    "main =\n  reports\n    |> List.map f\n  done\n"
    "main = INDENT reports |> List . map f NEWLINE done DEDENT EOF" [];

  check "else closes the then block without ending the expression"
    "f x =\n  if x then\n    a\n  else\n    b\n"
    "f x = INDENT if x then INDENT a DEDENT else INDENT b DEDENT DEDENT EOF" [];

  check "layout is off inside brackets" "xs = [\n  1,\n  2\n]\n"
    "xs = [ 1 , 2 ] EOF" [];

  check "comments and blank lines produce no tokens"
    "a = 1 -- note\n\n  -- only a comment\nb = 2.5\n"
    "a = 1 NEWLINE b = 2.5 EOF" [];

  check "text keeps its raw content, escapes included"
    "a = \"say \\\"hi\\\" to {name}\"\n" "a = \"say \\\"hi\\\" to {name}\" EOF"
    [];

  check "lexing continues after each error" "a = \"oops\nb = 1 ; c\n\tz\n"
    "a = NEWLINE b = 1 c INDENT z DEDENT EOF"
    [
      "unterminated text";
      "unexpected character";
      "tabs are not allowed, indent with spaces";
    ];

  check "a dedent between two levels stays in the inner block"
    "a =\n    b\n  c\n" "a = INDENT b NEWLINE c DEDENT EOF"
    [
      "expected this line at column 5, like the rest of its block, or at \
       column 1 to close the block";
    ];

  check "a minus before a digit is a negative literal"
    "a = f -1 (-1) [-1, 2] -2.5\n" "a = f -1 ( -1 ) [ -1 , 2 ] -2.5 EOF" [];

  check "a minus after an operand is subtraction"
    "a = x-1 + x - 1 + f(x)-1 + [y]-2 + \"t\"-3\n"
    "a = x - 1 + x - 1 + f ( x ) - 1 + [ y ] - 2 + \"t\" - 3 EOF" [];

  check "a line starting with a negative literal is not a continuation"
    "sign n =\n  when n is\n    0 -> a\n    -1 -> b\n    - 1\n"
    "sign n = INDENT when n is INDENT 0 -> a NEWLINE -1 -> b - 1 DEDENT DEDENT \
     EOF"
    [];

  let invalid_utf8 =
    [
      ("an overlong form", "\xC0\xAF");
      ("an overlong three-byte form", "\xE0\x80\xAF");
      ("a surrogate", "\xED\xA0\x80");
      ("a code point above U+10FFFF", "\xF4\x90\x80\x80");
      ("a byte that never starts UTF-8", "\xFF");
      ("a lone continuation byte", "\x80");
      ("a truncated sequence", "\xE2\x82");
      ("a truncated four-byte sequence", "\xF0\x9F\x98");
      ("adjacent malformed sequences", "\xFF\xC0\xAF\x80");
    ]
  in
  List.iter
    (fun (kind, bytes) ->
      List.iter
        (fun (place, before, after, expected_tokens) ->
          let source = before ^ bytes ^ after in
          let offset = String.length before in
          let { Lexer.tokens; errors; _ } =
            Lexer.tokenize ~path:"test.sari" source
          in
          let actual_tokens =
            String.concat " "
              (List.map (fun (token, _) -> Token.show token) tokens)
          in
          let expected_errors =
            [
              Diagnostic.make
                { Span.start = offset; stop = offset + String.length bytes }
                "invalid UTF-8";
            ]
          in
          if actual_tokens <> expected_tokens || errors <> expected_errors then (
            incr failures;
            Printf.eprintf "FAIL %s in %s\n  tokens: %s\n  errors: %s\n" kind
              place actual_tokens
              (String.concat "; "
                 (List.map
                    (fun { Diagnostic.span = { start; stop }; message; _ } ->
                      Printf.sprintf "%d-%d %s" start stop message)
                    errors))))
        [
          ("a text literal", "a = \"x", "y\"\n", "a = \"x" ^ bytes ^ "y\" EOF");
          ("a comment", "a = 1 -- x", "y\nb = 2\n", "a = 1 NEWLINE b = 2 EOF");
          ("between tokens", "a = b ", " c\n", "a = b c EOF");
        ])
    invalid_utf8;

  check "unterminated text with invalid UTF-8 reports both" "a = \"\xFF\n"
    "a = EOF"
    [ "unterminated text"; "invalid UTF-8" ];

  check "2-, 3- and 4-byte characters lex in literals and comments"
    "-- caf\xC3\xA9 \xE2\x82\xAC \xF0\x9F\x98\x80\n\
     a = \"\xC3\xA9\xE2\x82\xAC\xF0\x9F\x98\x80\" -- \xF0\x9F\x98\x80\n"
    "a = \"\xC3\xA9\xE2\x82\xAC\xF0\x9F\x98\x80\" EOF" [];

  check "a valid non-ASCII character between tokens is unexpected"
    "a = \xE2\x82\xAC b\n" "a = b EOF" [ "unexpected character" ];

  let { Lexer.tokens; _ } = Lexer.tokenize ~path:"test.sari" "try as" in
  if List.map fst tokens <> Token.[ Keyword "try"; Keyword "as"; Eof ] then (
    incr failures;
    prerr_endline "FAIL try and as are keywords");

  let { Lexer.comments; _ } =
    Lexer.tokenize ~path:"test.sari" "-- a\nx = 1 -- b\n"
  in
  if comments <> Span.[ { start = 0; stop = 4 }; { start = 11; stop = 15 } ]
  then (
    incr failures;
    prerr_endline "FAIL comments are kept with their spans");

  let example =
    In_channel.with_open_bin "../../examples/links.sari" In_channel.input_all
  in
  let { Lexer.errors; _ } = Lexer.tokenize ~path:"test.sari" example in
  if errors <> [] then (
    incr failures;
    prerr_endline "FAIL examples/links.sari has lexical errors");

  if !failures > 0 then exit 1
