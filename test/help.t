`sari --help` and `sari -h` list the commands by group on stdout and exit 0.

  $ sari --help
  usage: sari [--rich-errors | --short-errors] FILE [ARGS...]
         sari [--rich-errors | --short-errors] COMMAND [ARGS...]
  
  Run and check:
    check   type-check a file, or every source of a package
    run     run the main of a file on the interpreter, same as sari FILE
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
  SARI_TIMINGS set, every command prints the time of each compiler phase.
  
  Run sari COMMAND --help for the flags of one command.
  $ sari -h > short
  $ sari --help | cmp - short

No line of the help is wider than 80 columns.

  $ sari --help | awk 'length > 80'

`sari` with no arguments prints the same help on stderr and exits 2.

  $ sari 2> stderr
  [2]
  $ sari --help | cmp - stderr
  $ sari --rich-errors 2>&1 >/dev/null | cmp - stderr
  $ sari --help extra 2>&1 >/dev/null | cmp - stderr

`sari COMMAND --help` prints the usage and flags of one command and exits 0.

  $ sari build --help
  usage: sari build [--debug] [--jobs N] [--emit-c] FILE [-o OUT]
         sari build --emit-ir | --emit-rc FILE
  
    --debug    check memory at run time, compiling the C at -O1
    --jobs N   split the C into units and run up to N compilers at once
    --emit-c   keep the generated C as OUT.c, the units of --jobs in OUT.units
    --emit-ir  print the intermediate code and stop
    --emit-rc  print the code with reference counting and stop
    -o OUT     write the executable to OUT, by default FILE minus .sari
  $ sari fmt -h
  usage: sari fmt FILE
         sari fmt --check FILE|DIR
         sari fmt --write FILE|DIR
  
    --check  list the files not formatted, changing none
    --write  format the files in place
    DIR      every source of the package of DIR
  $ sari lsp --help
  usage: sari lsp
  $ sari fetch --help
  usage: sari fetch [--locked] [DIR]
  
    --locked  download what sari.lock pins, changing no pin
    DIR       the package; without it, the package enclosing the current directory

A known command with bad arguments prints only its usage on stderr and
exits 2: a missing FILE, an unknown flag or one argument too many.

  $ sari build
  usage: sari build [--debug] [--jobs N] [--emit-c] FILE [-o OUT]
         sari build --emit-ir | --emit-rc FILE
  Run sari --help for all commands.
  [2]
  $ sari build --fast main.sari
  usage: sari build [--debug] [--jobs N] [--emit-c] FILE [-o OUT]
         sari build --emit-ir | --emit-rc FILE
  Run sari --help for all commands.
  [2]
  $ sari check a.sari b.sari
  usage: sari check FILE|DIR
  Run sari --help for all commands.
  [2]
  $ sari fmt --check
  usage: sari fmt FILE
         sari fmt --check FILE|DIR
         sari fmt --write FILE|DIR
  Run sari --help for all commands.
  [2]
  $ sari test --filter
  usage: sari test [--filter TEXT] [--list] FILE|DIR
  Run sari --help for all commands.
  [2]

An unknown command, or an unknown flag in its place, names it and exits 2.

  $ sari bogus
  sari: unknown command bogus
  Run sari --help for all commands.
  [2]
  $ sari --hlep
  sari: unknown command --hlep
  Run sari --help for all commands.
  [2]
