`voxi FILE` type-checks a file, then runs its `main` with the arguments
after the file name. Flags after the file belong to the program.

  $ voxi hello.voxi world "two words"
  hello, world
  hello, two words
  $ voxi hello.voxi --help
  hello, --help
  $ voxi --short-errors hello.voxi a
  hello, a

`voxi run FILE` is the explicit form, for a file named like a command. A
word that names a command is always that command; a path to the same file
runs it, with or without `.voxi`.

  $ cp hello.voxi check
  $ voxi check
  usage: voxi check FILE|DIR
  Run voxi --help for all commands.
  [2]
  $ voxi ./check one
  hello, one
  $ voxi run check two
  hello, two

A missing file ending in `.voxi` reports it missing; any other word that is
not a command or a file, a directory among them, is an unknown command.

  $ voxi missing.voxi
  voxi: missing.voxi: No such file or directory
  [1]
  $ voxi missing
  voxi: unknown command missing
  Run voxi --help for all commands.
  [2]
  $ mkdir folder
  $ voxi folder
  voxi: unknown command folder
  Run voxi --help for all commands.
  [2]

A file with errors does not run: they print as with `voxi check`, exit 1.

  $ voxi run broken.voxi
  broken.voxi:2:24: expected Text, found Int
  <std>/Console.voxi:4:11: note: Console.print declares this parameter type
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
  FAIL hello.voxi:7 fails
    left:  2
    right: 3
  1 passed, 1 failed
  [1]

  $ voxi test library.voxi
  ok doubles
  1 passed, 0 failed

  $ voxi test broken.voxi
  broken.voxi:2:24: expected Text, found Int
  <std>/Console.voxi:4:11: note: Console.print declares this parameter type
  [1]

A test that exhausts the stack fails, and the others still run.

  $ voxi test deep.voxi
  ok before
  FAIL deep.voxi:6 overflows
  ok after
  2 passed, 1 failed
  [1]

Tests have no capability except the handlers their `with` supplies.

  $ voxi test handlers.voxi
  ok a test supplies its own handlers
  1 passed, 0 failed

Every example with tests passes them.

  $ for example in ../../../examples/*.voxi; do voxi test $example; done
  ok the exit status passes through
  ok a signal is 128 plus its number
  ok a missing program is 127
  ok CHECK_TIMEOUT_MS sets the deadline
  ok a malformed CHECK_TIMEOUT_MS starts nothing
  ok bytes after invalid UTF-8 are left out
  6 passed, 0 failed
  ok a missing host is reported
  ok escapes keep braces and quotes
  ok pairs are trimmed and blank lines and comments skipped
  ok a value keeps every = after the first
  ok a line without = is reported by number
  ok an empty key is reported by number
  ok a malformed port is reported
  7 passed, 0 failed
  ok the chunk lengths add up
  1 passed, 0 failed
  ok a timeout is reported as dead
  ok any response is alive, with the time it took
  2 passed, 0 failed
  ok the reports keep the order of the URLs
  ok a deadline of zero leaves every link dead
  ok LINKS_LIMIT below 1 stops the batch
  ok a malformed LINKS_TIMEOUT_MS stops the batch
  4 passed, 0 failed
  ok blank lines and comments are skipped
  ok keys and values are trimmed and keep every = after the first
  ok the first line with the key wins
  ok a line without = or with an empty key is reported by number
  4 passed, 0 failed
  ok areas add up
  ok count ignores the shape
  2 passed, 0 failed
  ok words are split on runs of spaces, tabs, CR and form feed, not on vertical tab or NUL
  ok words keep their case and every scalar of their UTF-8
  ok a blank line counts nothing
  ok counting a line leaves the earlier counts unchanged
  4 passed, 0 failed

`links.voxi` runs; nothing listens on port 1, so the link is dead.

  $ voxi run ../../../examples/links.voxi http://127.0.0.1:1/
  http://127.0.0.1:1/	DEAD	connection refused
  0 alive, 1 dead
  [1]

`config.voxi` reads `key=value` lines from the file named by its first
argument and prints the host and port, or the first problem.

  $ voxi run ../../../examples/config.voxi ../../../examples/settings.txt
  example.org:8080

  $ printf 'host=example.org\nport=http\n' > bad-port.txt
  $ printf 'host=example.org\n\nport\n' > bad-line.txt
  $ printf 'host=example.org\n=8080\n' > empty-key.txt
  $ for file in bad-port.txt bad-line.txt empty-key.txt missing.txt; do voxi run ../../../examples/config.voxi $file; done
  bad port: http
  line 3: expected key=value
  line 2: expected key=value
  missing.txt: missing
  $ voxi run ../../../examples/config.voxi
  usage: config FILE
