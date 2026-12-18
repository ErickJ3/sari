`voxi --help` and `voxi -h` list the commands by group on stdout and exit 0.

  $ voxi --help
  usage: voxi [--rich-errors | --short-errors] FILE [ARGS...]
         voxi [--rich-errors | --short-errors] COMMAND [ARGS...]
  
  Run and check:
    check   type-check a file, or every source of a package
    run     run the main of a file on the interpreter, same as voxi FILE
    test    run the tests of a file or of a package
    build   compile a file to an executable with the C compiler
  
  Packages:
    init    create a package in a new directory
    fetch   download the dependencies of a package
    update  fetch one dependency again and pin its new ref
  
  Tools:
    doc     print the exports of a module with their doc comments
    fmt     print a file in the canonical layout, or check or fix it
    lsp     serve the language server on stdin and stdout
    lex     print the tokens of a file
    parse   print the syntax tree of a file
  
  Errors show their source line and an underline when standard error is a
  terminal, one line each otherwise; --rich-errors and --short-errors force
  either form. The C compiler is $CC, or cc when CC is not set. With
  VOXI_TIMINGS set, every command prints the time of each compiler phase.
  
  Run voxi COMMAND --help for the flags of one command.
  $ voxi -h > short
  $ voxi --help | cmp - short

No line of the help is wider than 80 columns.

  $ voxi --help | awk 'length > 80'

`voxi` with no arguments prints the same help on stderr and exits 2.

  $ voxi 2> stderr
  [2]
  $ voxi --help | cmp - stderr
  $ voxi --rich-errors 2>&1 >/dev/null | cmp - stderr
  $ voxi --help extra 2>&1 >/dev/null | cmp - stderr

`voxi COMMAND --help` prints the usage and flags of one command and exits 0.

  $ voxi build --help
  usage: voxi build [--debug] [--jobs N] [--emit-c] FILE [-o OUT]
         voxi build --emit-ir | --emit-rc FILE
  
    --debug    check memory at run time, compiling the C at -O1
    --jobs N   split the C into units and run up to N compilers at once
    --emit-c   keep the generated C as OUT.c, the units of --jobs in OUT.units
    --emit-ir  print the intermediate code and stop
    --emit-rc  print the code with reference counting and stop
    -o OUT     write the executable to OUT, by default FILE minus .voxi
  $ voxi fmt -h
  usage: voxi fmt FILE
         voxi fmt --check FILE|DIR
         voxi fmt --write FILE|DIR
  
    --check  list the files not formatted, changing none
    --write  format the files in place
    DIR      every source of the package of DIR
  $ voxi lsp --help
  usage: voxi lsp
  $ voxi fetch --help
  usage: voxi fetch [--locked] [DIR]
  
    --locked  download what voxi.lock pins, changing no pin
    DIR       the package; without it, the package enclosing the current directory

A known command with bad arguments prints only its usage on stderr and
exits 2: a missing FILE, an unknown flag or one argument too many.

  $ voxi build
  usage: voxi build [--debug] [--jobs N] [--emit-c] FILE [-o OUT]
         voxi build --emit-ir | --emit-rc FILE
  Run voxi --help for all commands.
  [2]
  $ voxi build --fast main.voxi
  usage: voxi build [--debug] [--jobs N] [--emit-c] FILE [-o OUT]
         voxi build --emit-ir | --emit-rc FILE
  Run voxi --help for all commands.
  [2]
  $ voxi check a.voxi b.voxi
  usage: voxi check FILE|DIR
  Run voxi --help for all commands.
  [2]
  $ voxi fmt --check
  usage: voxi fmt FILE
         voxi fmt --check FILE|DIR
         voxi fmt --write FILE|DIR
  Run voxi --help for all commands.
  [2]
  $ voxi test --filter
  usage: voxi test [--filter TEXT] [--list] FILE|DIR
  Run voxi --help for all commands.
  [2]

An unknown command, or an unknown flag in its place, names it and exits 2.

  $ voxi bogus
  voxi: unknown command bogus
  Run voxi --help for all commands.
  [2]
  $ voxi --hlep
  voxi: unknown command --hlep
  Run voxi --help for all commands.
  [2]
