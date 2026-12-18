`Stdin.line` reads a long input in a tail-recursive loop, in constant stack
on the interpreter and without a leak in a `--debug` build.

  $ awk 'BEGIN { for (i = 1; i <= 100000; i++) print "line " i }' > input.txt
  $ sari run count.sari < input.txt
  100000 lines, 988895 bytes
  $ sari build --debug count.sari -o count
  $ ./count < input.txt
  100000 lines, 988895 bytes

A read error gives `Failed` with the system's message, in both backends.

  $ mkdir folder
  $ sari run error.sari < folder
  Is a directory
  $ sari build --debug error.sari -o error
  $ ./error < folder
  Is a directory
