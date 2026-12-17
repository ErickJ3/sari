`voxi run` type-checks a file, then runs its `main` with the arguments after
the file name.

  $ voxi run hello.voxi world "two words"
  hello, world
  hello, two words

A file with errors does not run: they print as with `voxi check`, exit 1.

  $ voxi run broken.voxi
  broken.voxi:4:24: expected Text, found Int
  [1]

A file without `main` can be tested, not run.

  $ voxi run library.voxi
  library.voxi: no main to run
  [1]

An unreadable file does not run either.

  $ voxi run missing.voxi
  voxi: missing.voxi: No such file or directory
  [1]

A run that exhausts the stack is aborted with exit 2, after what it printed.

  $ cat > overflow.voxi <<'VOXI'
  > use Console
  > 
  > deeper : Int -> Int
  > deeper n = 1 + deeper (n + 1)
  > 
  > main : Console => List Text -> ()
  > main _ =
  >   Console.print "before"
  >   Console.print "{deeper 0}"
  > VOXI
  $ voxi run overflow.voxi
  before
  voxi: stack overflow
  [2]

`voxi test` runs the tests of the file, in order, and exits 1 if one fails.

  $ voxi test hello.voxi
  ok passes
  FAIL fails
  1 passed, 1 failed
  [1]

  $ voxi test library.voxi
  ok doubles
  1 passed, 0 failed

  $ voxi test broken.voxi
  broken.voxi:4:24: expected Text, found Int
  [1]

A test that exhausts the stack fails, and the others still run.

  $ voxi test deep.voxi
  ok before
  FAIL overflows
  ok after
  2 passed, 1 failed
  [1]

Tests have no capability except the handlers their `with` supplies.

  $ voxi test handlers.voxi
  ok a test supplies its own handlers
  1 passed, 0 failed

Every example with tests passes them.

  $ for example in ../../../examples/*.voxi; do voxi test $example; done
  ok a missing host is reported
  ok escapes keep braces and quotes
  2 passed, 0 failed
  ok a timeout is reported as dead
  1 passed, 0 failed
  ok areas add up
  ok count ignores the shape
  2 passed, 0 failed

`links.voxi` runs; the interpreter has no network access, so every URL is
dead.

  $ voxi run ../../../examples/links.voxi https://example.org
  https://example.org  DEAD  network access is not available
  0 alive, 1 dead
