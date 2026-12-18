`voxi build` type-checks a file as `voxi check` does, translates it to one C
file with the runtime, and compiles that with the system C compiler into an
executable.

  $ voxi build hello.voxi -o greet
  $ ./greet world "two words"
  hello, world
  hello, two words

Without `-o` the executable is named after the file, in the current
directory.

  $ voxi build hello.voxi && ./hello again
  hello, again

A file with errors is not built: they print as with `voxi check`, exit 1.

  $ voxi build broken.voxi
  broken.voxi:4:24: expected Text, found Int
  <std>/Console.voxi:2:11: note: Console.print declares this parameter type
  [1]

  $ voxi build library.voxi
  library.voxi: no main to build
  [1]

An output path that is a directory is refused.

  $ mkdir greeting && cp hello.voxi greeting.voxi && voxi build greeting.voxi
  voxi: greeting is a directory; use -o
  [1]

`--emit-c` keeps the C file next to the executable.

  $ voxi build --emit-c hello.voxi -o kept && ls kept.c && ./kept c
  kept.c
  hello, c

A file whose name does not end in `.voxi` gives its name followed by `.out`.

  $ cp hello.voxi plain && voxi build plain && ./plain.out p
  hello, p

An output that cannot be written is refused before the C compiler runs.

  $ voxi build hello.voxi -o missing/greet
  voxi: cannot write missing/greet: No such file or directory
  [1]

`CC` chooses the C compiler. It is a shell command, as in make, so it may
carry words of its own. One that cannot run, or that fails, stops the
build.

  $ CC='cc -DUNUSED="two words"' voxi build hello.voxi -o flagged && ./flagged f
  hello, f

  $ CC=no-such-compiler voxi build hello.voxi -o none 2> /dev/null
  [1]
  $ CC=no-such-compiler voxi build hello.voxi -o none 2>&1 | tail -1
  voxi: no C compiler found (no-such-compiler); set CC

  $ CC=false voxi build hello.voxi -o none
  voxi: internal error: the C compiler failed on the generated code
  [2]

A `--debug` executable counts its live objects and fails with exit 3 if any
is left when `main` returns. With `VOXI_RC_STATS` it also prints how many
cells it allocated, reused in place, dup'd and dropped.

  $ voxi build --debug hello.voxi -o counted && VOXI_RC_STATS=1 ./counted a b
  hello, a
  hello, b
  voxi: 7 allocated, 0 reused, 2 dups, 7 drops

`--emit-c` and `--debug` go together: the kept C file is the debug one.

  $ voxi build --emit-c --debug hello.voxi -o both && grep -c '^#define VX_DEBUG' both.c
  1

A cell may have more than 255 fields, and a closure more than 255 captured
values: `==` sees every field and every value is released.

  $ {
  >   echo 'use Console'
  >   echo
  >   printf 'type W = W'; for i in $(seq 0 255); do printf ' Int'; done; echo
  >   echo
  >   echo 'main : Console => List Text -> ()'
  >   echo 'main _ ='
  >   printf '  w = W'; for i in $(seq 0 255); do printf ' %d' $i; done; echo
  >   printf '  v = W'; for i in $(seq 0 254); do printf ' %d' $i; done; echo ' 999'
  >   for i in $(seq 0 259); do echo "  x$i = $i"; done
  >   printf '  capture = \\n -> n'; for i in $(seq 0 259); do printf ' + x%d' $i; done; echo
  >   echo '  Console.print "{w == v} {w == w} {capture 1}"'
  > } > wide.voxi
  $ voxi run wide.voxi
  False True 33671
  $ voxi build --debug wide.voxi && ./wide
  False True 33671

Every example with a `main` builds. `links.voxi` has no network access, so
every URL is dead.

  $ for example in ../../../examples/*.voxi; do grep -q '^main ' $example && voxi build $example; done; ls links
  links
  $ ./links https://example.org
  https://example.org  DEAD  network access is not available
  0 alive, 1 dead

`config.voxi` reads a host and port from a file, and reports a malformed
port or line.

  $ ./config ../../../examples/settings.txt
  example.org:8080

  $ printf 'host=example.org\nport=http\n' > bad-port.txt
  $ printf 'host=example.org\n\nport\n' > bad-line.txt
  $ printf 'host=example.org\n=8080\n' > empty-key.txt
  $ for file in bad-port.txt bad-line.txt empty-key.txt missing.txt; do ./config $file; done
  bad port: http
  line 3: expected key=value
  line 2: expected key=value
  missing.txt: missing

A native executable runs `main` on a 64 MiB stack, so non-tail calls nest at
least 300,000 deep, as in the interpreter.

  $ cat > deep.voxi <<'VOXI'
  > use Console
  > 
  > sum : Int -> Int
  > sum 0 = 0
  > sum n = n + sum (n - 1)
  > 
  > through : Int -> Int
  > through n = nested through n
  > 
  > nested : (Int -> Int) -> Int -> Int
  > nested f n = if n == 0 then 0 else 1 + f (n - 1)
  > 
  > main : Console => List Text -> ()
  > main _ = Console.print "{sum 300000} {through 300000}"
  > VOXI
  $ voxi build deep.voxi && ./deep
  45000150000 300000
