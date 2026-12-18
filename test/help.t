`voxi --help` and `voxi -h` print one line per command on stdout and exit 0.

  $ voxi --help
  usage: voxi COMMAND ...
  
    check FILE                   type-check FILE and every module it uses
    check DIR                    type-check every source of the package of DIR
    run FILE [ARGS...]           run the main of FILE on the interpreter
    test [FLAGS] FILE            run the tests of FILE
    test [FLAGS] DIR             run the tests of the package of DIR
    build [FLAGS] FILE [-o OUT]  compile FILE to an executable with the C compiler
    doc MODULE                   print the exports of MODULE with their doc comments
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
  
  Test flags: --filter TEXT runs only the tests whose name contains TEXT, and
  --list prints the selected tests as FILE:LINE NAME without running them.
  Build flags: --debug checks memory at run time, --emit-c keeps the C file,
  --emit-ir and --emit-rc print the intermediate code and stop.
  The C compiler is $CC, or cc when CC is not set.
  With VOXI_TIMINGS set, every command prints the wall time of each compiler
  phase on standard error.
  Without DIR, fetch and update work on the package that encloses the current
  directory.
  $ voxi -h > short
  $ voxi --help | cmp - short

Arguments that match no command print the usage on stderr and exit 2.

  $ voxi --hlep
  usage: voxi (lex | parse | check | fmt) FILE | voxi check DIR | voxi test [--filter TEXT] [--list] (FILE | DIR) | voxi fmt (--check | --write) (FILE | DIR) | voxi run FILE [ARGS...] | voxi build [--emit-c | --emit-ir | --emit-rc] [--debug] FILE [-o OUT] | voxi fetch [--locked] [DIR] | voxi update NAME [DIR] | voxi init NAME | voxi doc MODULE | voxi lsp
  [2]
  $ voxi --help extra 2>&1 >/dev/null
  usage: voxi (lex | parse | check | fmt) FILE | voxi check DIR | voxi test [--filter TEXT] [--list] (FILE | DIR) | voxi fmt (--check | --write) (FILE | DIR) | voxi run FILE [ARGS...] | voxi build [--emit-c | --emit-ir | --emit-rc] [--debug] FILE [-o OUT] | voxi fetch [--locked] [DIR] | voxi update NAME [DIR] | voxi init NAME | voxi doc MODULE | voxi lsp
  [2]
