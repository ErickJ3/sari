let rich_errors = ref false

(* Each file is indexed once, when an error or a note first points into it. *)
let report_files files =
  let render = if !rich_errors then Report.rich else Report.short in
  let indexed = Hashtbl.create 8 in
  let sources path =
    match Hashtbl.find_opt indexed path with
    | Some source -> Some source
    | None ->
        List.find_map
          (fun (file, text, _) ->
            if file = path then (
              let source = Report.index text in
              Hashtbl.add indexed path source;
              Some source)
            else None)
          files
  in
  List.fold_left
    (fun status (path, _, errors) ->
      List.iter
        (fun diagnostic ->
          prerr_string (Report.diagnostic ~render ~sources ~path diagnostic))
        errors;
      if errors = [] then status else 1)
    0 files

let report path source errors = report_files [ (path, source, errors) ]

let lex path source =
  let { Lexer.tokens; errors; _ } = Lexer.tokenize ~path source in
  List.iter
    (fun (token, { Span.start; _ }) ->
      let line, column = Span.line_and_column source start in
      Printf.printf "%d:%d %s\n" line column (Token.show token))
    tokens;
  report path source errors

let parse path source =
  let file, errors = Parser.parse ~path source in
  print_string (Ast.show file);
  flush stdout;
  report path source errors

let report_all (result : Program.result) = report_files result.files

(* The checked program, or the status to exit with after its errors. *)
let program path source =
  let root = Package.root path in
  let packages =
    match root with
    | Some root -> Package.packages root
    | None -> Ok (fun _ -> [])
  in
  match packages with
  | Error message ->
      prerr_endline ("voxi: " ^ message);
      Error 1
  | Ok packages ->
      let result = Program.program ~packages ?root path source in
      let status = report_all result in
      if status = 0 then Ok result.modules else Error status

let check path source =
  match program path source with Ok _ -> 0 | Error status -> status

(* Each source is checked as its own program, so a module several of them load
   comes back once per program. Its errors are the same each time except for
   an import cycle, which each program reports at the import that closes it
   from its own root: a cycle is kept from the first source, in path order,
   that finds it. The package's own modules come in path order, then the
   modules of other packages as they were first loaded. *)
let check_package root =
  match Package.packages root with
  | Error message ->
      prerr_endline ("voxi: " ^ message);
      1
  | Ok packages ->
      let entry = Filename.concat root "main.voxi" in
      let files = Hashtbl.create 16 and loaded = ref [] and status = ref 0 in
      let cycles = Hashtbl.create 4 in
      let fresh path (diagnostic : Diagnostic.t) =
        match Loader.cycle diagnostic.message with
        | Some cycle when Hashtbl.mem cycles cycle -> false
        | Some cycle ->
            Hashtbl.add cycles cycle ();
            true
        | None -> (
            match Hashtbl.find_opt files path with
            | Some (_, _, kept) -> not (List.mem diagnostic kept)
            | None -> true)
      in
      let keep (path, source, errors) =
        let errors = List.filter (fresh path) errors in
        match Hashtbl.find_opt files path with
        | Some (_, _, kept) ->
            Hashtbl.replace files path
              ( path,
                source,
                List.stable_sort Diagnostic.by_start (kept @ errors) )
        | None ->
            Hashtbl.add files path (path, source, errors);
            loaded := path :: !loaded
      in
      let sources = Package.sources root in
      (* shortcut: a module shared by several sources is checked once per
         source that loads it; load them as one program when packages grow
         large. *)
      List.iter
        (fun path ->
          match In_channel.with_open_bin path In_channel.input_all with
          | exception Sys_error message ->
              prerr_endline ("voxi: " ^ message);
              status := 1
          | source ->
              List.iter keep
                (Program.program ~packages ~root ~entry:(path = entry) path
                   source)
                  .files)
        sources;
      let others =
        List.filter (fun path -> not (List.mem path sources)) (List.rev !loaded)
      in
      let order = List.filter (Hashtbl.mem files) sources @ others in
      max !status (report_files (List.map (Hashtbl.find files) order))

let check_directory directory =
  match Package.enclosing directory with
  | None ->
      prerr_endline ("voxi: " ^ directory ^ " is not inside a package");
      1
  | Some root -> (
      try check_package root
      with Sys_error message ->
        prerr_endline ("voxi: " ^ message);
        1)

(* The package that encloses the current directory, or the current directory,
   whose missing manifest is then the error. *)
let current_package () =
  Option.value
    (Package.enclosing Filename.current_dir_name)
    ~default:Filename.current_dir_name

let package_command = function
  | Ok () -> 0
  | Error message ->
      prerr_endline ("voxi: " ^ message);
      1

let init name =
  match Package.init name with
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
  if not (Eval.has_main modules) then (
    prerr_endline (path ^ ": no main to run");
    exit 1);
  List.iteri
    (fun index argument ->
      if not (String.is_valid_utf_8 argument) then (
        Printf.eprintf "voxi: argument %d is not valid UTF-8\n" (index + 1);
        exit 1))
    arguments;
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  match Eval.run_main modules arguments with
  | status -> status
  | exception Stack_overflow -> aborted "stack overflow"
  | exception Out_of_memory -> aborted "out of memory"
  | exception Eval.Constant_cycle name ->
      aborted ("constant " ^ name ^ " depends on itself")

let test path source =
  let results =
    List.map
      (fun (name, body) ->
        let passed =
          try body () with Stack_overflow | Eval.Constant_cycle _ -> false
        in
        print_endline ((if passed then "ok " else "FAIL ") ^ name);
        passed)
      (Eval.tests (checked path source))
  in
  let failed = List.length (List.filter not results) in
  Printf.printf "%d passed, %d failed\n" (List.length results - failed) failed;
  if failed = 0 then 0 else 1

type build_options = {
  emit_c : bool;
  emit_ir : bool;
  emit_rc : bool;
  debug : bool;
  output : string option;
}

let default_output path =
  let base = Filename.basename path in
  match Filename.chop_suffix_opt ~suffix:".voxi" base with
  | Some name -> name
  | None -> base ^ ".out"

let build_modules options path modules =
  match Emit.main_of modules with
  | None ->
      prerr_endline (path ^ ": no main to build");
      1
  | Some main when options.emit_ir ->
      print_string (Ir_print.program (Emit.ir_program modules ~main));
      0
  | Some main when options.emit_rc ->
      print_string (Ir_print.program (Emit.rc_program modules ~main));
      0
  | Some main -> (
      let output = Option.value options.output ~default:(default_output path) in
      if Sys.file_exists output && Sys.is_directory output then (
        Printf.eprintf "voxi: %s is a directory; use -o\n" output;
        1)
      else
        match Cc.unwritable output with
        | Some reason ->
            Printf.eprintf "voxi: cannot write %s: %s\n" output reason;
            1
        | None -> (
            let c_file =
              if options.emit_c then output ^ ".c"
              else Filename.temp_file "voxi" ".c"
            in
            let result =
              Fun.protect
                ~finally:(fun () ->
                  if not options.emit_c then Sys.remove c_file)
                (fun () ->
                  let c = Emit.c_program ~debug:options.debug modules ~main in
                  Out_channel.with_open_bin c_file (fun channel ->
                      Out_channel.output_string channel c);
                  let libraries =
                    if Emit.uses_net main then Emit.net_flags else []
                  in
                  Cc.compile ~libraries ~c_file ~output ())
            in
            match result with
            | Ok () -> 0
            | Error (No_compiler cc) ->
                Printf.eprintf "voxi: no C compiler found (%s); set CC\n" cc;
                1
            | Error Compiler_failed ->
                prerr_endline
                  "voxi: internal error: the C compiler failed on the \
                   generated code";
                2))

let build options path source =
  let modules = checked path source in
  match build_modules options path modules with
  | status -> status
  | exception Lower.Too_large message ->
      Printf.eprintf "voxi: the native backend cannot build %s: %s\n" path
        message;
      1

let build_arguments arguments =
  let rec go options path = function
    | "--emit-c" :: rest -> go { options with emit_c = true } path rest
    | "--emit-ir" :: rest -> go { options with emit_ir = true } path rest
    | "--emit-rc" :: rest -> go { options with emit_rc = true } path rest
    | "--debug" :: rest -> go { options with debug = true } path rest
    | "-o" :: output :: rest ->
        go { options with output = Some output } path rest
    | file :: rest when path = None && not (String.starts_with ~prefix:"-" file)
      ->
        go options (Some file) rest
    | [] -> Option.map (fun path -> (options, path)) path
    | _ -> None
  in
  go
    {
      emit_c = false;
      emit_ir = false;
      emit_rc = false;
      debug = false;
      output = None;
    }
    None arguments

let format path source =
  match Formatter.format ~path source with
  | Error errors -> report path source errors
  | Ok formatted ->
      print_string formatted;
      0

type fmt_mode = Check | Write

let skipped path reason =
  prerr_endline (path ^ ": skipped, " ^ reason);
  1

(* --check reads through a symbolic link like every command that only reads;
   --write skips one, since a rename would turn the link into a copy and
   writing through it could change a file of another package. *)
let format_file mode path =
  let stat = if mode = Check then Unix.stat else Unix.lstat in
  match stat path with
  | exception Unix.Unix_error (error, _, _) ->
      prerr_endline ("voxi: " ^ path ^ ": " ^ Unix.error_message error);
      1
  | { st_kind = S_LNK; _ } -> skipped path "symbolic link"
  | { st_kind = S_REG; _ } as stats -> (
      match In_channel.with_open_bin path In_channel.input_all with
      | exception Sys_error message ->
          prerr_endline ("voxi: " ^ message);
          1
      | source -> (
          match Formatter.format ~path source with
          | Error errors -> report path source errors
          | Ok formatted when formatted = source -> 0
          | Ok _ when mode = Check ->
              prerr_endline (path ^ ": not formatted, run voxi fmt --write");
              1
          | Ok formatted -> (
              (* A rename could replace a read-only file, but its mode says
                 it is not to be changed. *)
              match Unix.access path [ W_OK ] with
              | exception Unix.Unix_error (error, _, _) ->
                  skipped path (Unix.error_message error)
              | () -> (
                  match Rewrite.replace path stats formatted with
                  | Ok () -> 0
                  | Error reason -> skipped path reason))))
  | _ -> skipped path "not a regular file"

let format_package mode directory =
  match Package.enclosing directory with
  | None ->
      prerr_endline ("voxi: " ^ directory ^ " is not inside a package");
      1
  | Some root -> (
      try
        List.fold_left
          (fun status path -> max status (format_file mode path))
          0 (Package.sources root)
      with Sys_error message ->
        prerr_endline ("voxi: " ^ message);
        1)

let format_in_place mode path =
  if Sys.file_exists path && Sys.is_directory path then format_package mode path
  else format_file mode path

let help =
  {|usage: voxi COMMAND ...

  check FILE                   type-check FILE and every module it uses
  check DIR                    type-check every source of the package of DIR
  run FILE [ARGS...]           run the main of FILE on the interpreter
  test FILE                    run the tests of FILE
  build [FLAGS] FILE [-o OUT]  compile FILE to an executable with the C compiler
  fmt FILE                     print FILE in the canonical layout
  fmt --check FILE|DIR         list FILE or the package sources not formatted
  fmt --write FILE|DIR         format FILE or every package source in place
  fetch [DIR]                  download the dependencies of the package in DIR
  fetch --locked [DIR]         download what voxi.lock pins, changing no pin
  update NAME [DIR]            fetch dependency NAME again and pin its new ref
  init NAME                    create package NAME in a new directory NAME
  lex FILE                     print the tokens of FILE
  parse FILE                   print the syntax tree of FILE
  lsp                          serve the language server on stdin and stdout
  --help, -h                   print this help

Errors show their source line and an underline when standard error is a
terminal, one line each otherwise; --rich-errors or --short-errors before the
command forces either form.

Build flags: --debug checks memory at run time, --emit-c keeps the C file,
--emit-ir and --emit-rc print the intermediate code and stop.
The C compiler is $CC, or cc when CC is not set.
Without DIR, fetch and update work on the package that encloses the current
directory.
|}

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
  let arguments =
    match List.tl (Array.to_list Sys.argv) with
    | "--rich-errors" :: rest ->
        rich_errors := true;
        rest
    | "--short-errors" :: rest -> rest
    | arguments ->
        rich_errors := Unix.isatty Unix.stderr;
        arguments
  in
  match arguments with
  | [ "lex"; path ] -> run lex path
  | [ "parse"; path ] -> run parse path
  | [ "check"; path ] when Sys.file_exists path && Sys.is_directory path ->
      exit (check_directory path)
  | [ "check"; path ] -> run check path
  | [ "fetch" ] -> exit (package_command (Package.fetch (current_package ())))
  | [ "fetch"; "--locked" ] ->
      exit (package_command (Package.fetch_locked (current_package ())))
  | [ "fetch"; "--locked"; directory ] ->
      exit (package_command (Package.fetch_locked directory))
  | [ "fetch"; directory ] -> exit (package_command (Package.fetch directory))
  | [ "update"; name ] ->
      exit (package_command (Package.update (current_package ()) name))
  | [ "update"; name; directory ] ->
      exit (package_command (Package.update directory name))
  | [ "init"; name ] -> exit (init name)
  | [ "fmt"; "--check"; path ] -> exit (format_in_place Check path)
  | [ "fmt"; "--write"; path ] -> exit (format_in_place Write path)
  | [ "fmt"; path ] -> run format path
  | [ "test"; path ] -> run test path
  | "run" :: path :: arguments -> run (run_program arguments) path
  | "build" :: arguments when Option.is_some (build_arguments arguments) ->
      let options, path = Option.get (build_arguments arguments) in
      run (build options) path
  | [ ("--help" | "-h") ] ->
      print_string help;
      exit 0
  | [ "lsp" ] ->
      set_binary_mode_in stdin true;
      set_binary_mode_out stdout true;
      exit (Server.serve stdin stdout)
  | _ ->
      prerr_endline
        "usage: voxi (lex | parse | check | fmt | test) FILE | voxi check DIR \
         | voxi fmt (--check | --write) (FILE | DIR) | voxi run FILE [ARGS...] \
         | voxi build [--emit-c | --emit-ir | --emit-rc] [--debug] FILE [-o \
         OUT] | voxi fetch [--locked] [DIR] | voxi update NAME [DIR] | voxi \
         init NAME | voxi lsp";
      exit 2
