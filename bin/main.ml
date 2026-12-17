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

let report_all (result : Infer.result) =
  List.fold_left
    (fun status (path, source, errors) ->
      max status (report path source errors))
    0 result.files

(* The checked program, or the status to exit with after its errors. *)
let program path source =
  let directory = Filename.dirname path in
  let packages =
    if Package.has_manifest directory then Package.packages directory
    else Ok (fun _ -> [])
  in
  match packages with
  | Error message ->
      prerr_endline ("voxi: " ^ message);
      Error 1
  | Ok packages ->
      let result = Infer.program ~packages path source in
      let status = report_all result in
      if status = 0 then Ok result.modules else Error status

let check path source =
  match program path source with Ok _ -> 0 | Error status -> status

let fetch directory =
  match Package.fetch directory with
  | Ok () -> 0
  | Error message ->
      prerr_endline ("voxi: " ^ message);
      1

(* Exit 1: the program did not run. Exit 2: the run was aborted. *)
let aborted message =
  flush stdout;
  prerr_endline ("voxi: " ^ message);
  exit 2

let checked path source =
  match program path source with
  | Ok modules -> modules
  | Error status -> exit status

let run_program arguments path source =
  let modules = checked path source in
  if not (Interp.has_main modules) then (
    prerr_endline (path ^ ": no main to run");
    exit 1);
  List.iteri
    (fun index argument ->
      if not (String.is_valid_utf_8 argument) then (
        Printf.eprintf "voxi: argument %d is not valid UTF-8\n" (index + 1);
        exit 1))
    arguments;
  match Interp.run_main modules arguments with
  | () -> 0
  | exception Stack_overflow -> aborted "stack overflow"
  | exception Out_of_memory -> aborted "out of memory"

let test path source =
  let results =
    List.map
      (fun (name, body) ->
        let passed = try body () with Stack_overflow -> false in
        print_endline ((if passed then "ok " else "FAIL ") ^ name);
        passed)
      (Interp.tests (checked path source))
  in
  let failed = List.length (List.filter not results) in
  Printf.printf "%d passed, %d failed\n" (List.length results - failed) failed;
  if failed = 0 then 0 else 1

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
  (* 64 MiB of stack holds over 300,000 non-tail calls and overflows in
     under a second; the default gigabyte takes minutes to fill. *)
  Gc.set { (Gc.get ()) with stack_limit = 8 * 1024 * 1024 };
  let run command path =
    try exit (command path (In_channel.with_open_bin path In_channel.input_all))
    with Sys_error message ->
      prerr_endline ("voxi: " ^ message);
      exit 1
  in
  match List.tl (Array.to_list Sys.argv) with
  | [ "lex"; path ] -> run lex path
  | [ "parse"; path ] -> run parse path
  | [ "check"; path ] -> run check path
  | [ "fetch" ] -> exit (fetch Filename.current_dir_name)
  | [ "fetch"; directory ] -> exit (fetch directory)
  | [ "fmt"; path ] -> run (format ~check:false) path
  | [ "fmt"; "--check"; path ] -> run (format ~check:true) path
  | [ "test"; path ] -> run test path
  | "run" :: path :: arguments -> run (run_program arguments) path
  | [ "lsp" ] ->
      set_binary_mode_in stdin true;
      set_binary_mode_out stdout true;
      exit (Lsp.serve stdin stdout)
  | _ ->
      prerr_endline
        "usage: voxi (lex | parse | check | fmt [--check] | test) FILE | voxi \
         run FILE [ARGS...] | voxi fetch [DIR] | voxi lsp";
      exit 2
