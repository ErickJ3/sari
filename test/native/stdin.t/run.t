`Stdin.line` reads a long input in a tail-recursive loop, in constant stack
on the interpreter and without a leak in a `--debug` build.

  $ awk 'BEGIN { for (i = 1; i <= 100000; i++) print "line " i }' > input.txt
  $ voxi run count.voxi < input.txt
  100000 lines, 988895 bytes
  $ voxi build --debug count.voxi -o count
  $ ./count < input.txt
  100000 lines, 988895 bytes

A read error gives `Failed` with the system's message, in both backends.

  $ mkdir folder
  $ voxi run error.voxi < folder
  Is a directory
  $ voxi build --debug error.voxi -o error
  $ ./error < folder
  Is a directory
