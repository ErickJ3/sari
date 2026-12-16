open Voxi

let failures = ref 0

let check name source expected_tokens expected_errors =
  let { Lexer.tokens; errors } = Lexer.tokenize source in
  let actual_tokens =
    String.concat " " (List.map (fun (token, _) -> Token.show token) tokens)
  in
  let actual_errors = List.map snd errors in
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
    "a = NEWLINE b = 1 c z EOF"
    [
      "unterminated text";
      "unexpected character";
      "tabs are not allowed, indent with spaces";
    ];

  check "a dedent to an unknown level is reported" "a =\n    b\n  c\n"
    "a = INDENT b DEDENT NEWLINE c EOF"
    [ "indentation does not match an enclosing block" ];

  let example =
    In_channel.with_open_bin "../examples/links.voxi" In_channel.input_all
  in
  let { Lexer.errors; _ } = Lexer.tokenize example in
  if errors <> [] then (
    incr failures;
    prerr_endline "FAIL examples/links.voxi has lexical errors");

  if !failures > 0 then exit 1
