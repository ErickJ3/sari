open Voxi

let report path source errors =
  List.iter
    (fun ({ Span.start; _ }, message) ->
      let line, column = Span.line_and_column source start in
      Printf.eprintf "%s:%d:%d: %s\n" path line column message)
    errors;
  if errors = [] then 0 else 1

let lex path source =
  let { Lexer.tokens; errors; _ } = Lexer.tokenize source in
  List.iter
    (fun (token, { Span.start; _ }) ->
      let line, column = Span.line_and_column source start in
      Printf.printf "%d:%d %s\n" line column (Token.show token))
    tokens;
  report path source errors

let parse path source =
  let file, errors = Parser.parse source in
  print_string (Ast.show file);
  flush stdout;
  report path source errors

let check path source =
  List.fold_left
    (fun status (path, source, errors) ->
      max status (report path source errors))
    0 (Infer.program path source).files

let format ~check path source =
  match Formatter.format source with
  | Error errors -> report path source errors
  | Ok formatted when not check ->
      print_string formatted;
      0
  | Ok formatted when formatted = source -> 0
  | Ok _ ->
      prerr_endline (path ^ ": not formatted, run voxi fmt");
      1

let () =
  let run command path =
    try exit (command path (In_channel.with_open_bin path In_channel.input_all))
    with Sys_error message ->
      prerr_endline ("voxi: " ^ message);
      exit 2
  in
  match List.tl (Array.to_list Sys.argv) with
  | [ "lex"; path ] -> run lex path
  | [ "parse"; path ] -> run parse path
  | [ "check"; path ] -> run check path
  | [ "fmt"; path ] -> run (format ~check:false) path
  | [ "fmt"; "--check"; path ] -> run (format ~check:true) path
  | _ ->
      prerr_endline "usage: voxi (lex | parse | check | fmt [--check]) FILE";
      exit 2
