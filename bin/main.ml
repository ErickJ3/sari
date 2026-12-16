open Voxi

let lex path =
  let source = In_channel.with_open_bin path In_channel.input_all in
  let { Lexer.tokens; errors } = Lexer.tokenize source in
  List.iter
    (fun (token, { Span.start; _ }) ->
      let line, column = Span.line_and_column source start in
      Printf.printf "%d:%d %s\n" line column (Token.show token))
    tokens;
  List.iter
    (fun ({ Span.start; _ }, message) ->
      let line, column = Span.line_and_column source start in
      Printf.eprintf "%s:%d:%d: %s\n" path line column message)
    errors;
  if errors = [] then 0 else 1

let () =
  match List.tl (Array.to_list Sys.argv) with
  | [ "lex"; path ] -> (
      try exit (lex path)
      with Sys_error message ->
        prerr_endline ("voxi: " ^ message);
        exit 2)
  | _ ->
      prerr_endline "usage: voxi lex FILE";
      exit 2
