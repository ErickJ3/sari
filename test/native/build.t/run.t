`sari build` type-checks a file as `sari check` does, translates it to one C
file with the runtime, and compiles that with the system C compiler into an
executable.

  $ sari build hello.sari -o greet
  $ ./greet world "two words"
  hello, world
  hello, two words

Without `-o` the executable is named after the file, in the current
directory.

  $ sari build hello.sari && ./hello again
  hello, again

A file with errors is not built: they print as with `sari check`, exit 1.

  $ sari build broken.sari
  broken.sari:2:24: expected Text, found Int
  <std>/Console.sari:4:11: note: Console.print declares this parameter type
  [1]

  $ sari build library.sari
  library.sari: no main to build
  [1]

An output path that is a directory is refused.

  $ mkdir greeting && cp hello.sari greeting.sari && sari build greeting.sari
  sari: greeting is a directory; use -o
  [1]

`--emit-c` keeps the C file next to the executable.

  $ sari build --emit-c hello.sari -o kept && ls kept.c && ./kept c
  kept.c
  hello, c

A file whose name does not end in `.sari` gives its name followed by `.out`.

  $ cp hello.sari plain && sari build plain && ./plain.out p
  hello, p

An output that cannot be written is refused before the C compiler runs.

  $ sari build hello.sari -o missing/greet
  sari: cannot write missing/greet: No such file or directory
  [1]

`CC` chooses the C compiler. It is a shell command, as in make, so it may
carry words of its own. One that cannot run, or that fails, stops the
build.

  $ CC='cc -DUNUSED="two words"' sari build hello.sari -o flagged && ./flagged f
  hello, f

  $ CC=no-such-compiler sari build hello.sari -o none 2> /dev/null
  [1]
  $ CC=no-such-compiler sari build hello.sari -o none 2>&1 | tail -1
  sari: no C compiler found (no-such-compiler); set CC

  $ CC=false sari build hello.sari -o none
  sari: internal error: the C compiler failed on the generated code
  [2]

A `--debug` executable counts its live objects and fails with exit 3 if any
is left when `main` returns. With `SARI_RC_STATS` it also prints how many
cells it allocated, reused in place, dup'd and dropped.

  $ sari run hello.sari a b
  hello, a
  hello, b
  $ sari build --debug hello.sari -o counted && SARI_RC_STATS=1 ./counted a b
  hello, a
  hello, b
  sari: 7 allocated, 0 reused, 2 dups, 7 drops

`--emit-c` and `--debug` go together: the kept C file is the debug one.

  $ sari build --emit-c --debug hello.sari -o both && grep -c '^#define SR_DEBUG' both.c
  1

A cell may have more than 255 fields, and a closure more than 255 captured
values: `==` sees every field and every value is released.

  $ {
  >   printf 'type W = W'; for i in $(seq 0 255); do printf ' Int'; done; echo
  >   echo
  >   echo 'main : Console => List Text -> ()'
  >   echo 'main _ ='
  >   printf '  w = W'; for i in $(seq 0 255); do printf ' %d' $i; done; echo
  >   printf '  v = W'; for i in $(seq 0 254); do printf ' %d' $i; done; echo ' 999'
  >   for i in $(seq 0 259); do echo "  x$i = $i"; done
  >   printf '  capture = \\n -> n'; for i in $(seq 0 259); do printf ' + x%d' $i; done; echo
  >   echo '  Console.print "{w == v} {w == w} {capture 1}"'
  > } > wide.sari
  $ sari run wide.sari
  False True 33671
  $ sari build --debug wide.sari && ./wide
  False True 33671

Every example with a `main` builds. Nothing listens on port 1, so the link
is dead.

  $ for example in ../../../examples/*.sari; do grep -q '^main ' $example && sari build $example; done; ls links
  links
  $ ./links http://127.0.0.1:1/
  http://127.0.0.1:1/	DEAD	connection refused
  0 alive, 1 dead
  [1]

`config.sari` reads a host and port from a file, and reports a malformed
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

  $ cat > deep.sari <<'SARI'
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
  > SARI
  $ sari build deep.sari && ./deep
  45000150000 300000

`--jobs N` splits the C into units and compiles up to N at once, fewer
when there are fewer units, then links them. `--jobs 1`, the default,
keeps the one C file.

  $ sari build --emit-c --jobs 1 hello.sari -o one && cmp one.c kept.c && ls -d one.units
  ls: one.units: No such file or directory
  [1]
  $ sari build --jobs 4 hello.sari -o four && ./four j
  hello, j
  $ sari build --jobs 4 ../../../examples/links.sari -o links4 && ./links4 http://127.0.0.1:1/
  http://127.0.0.1:1/	DEAD	connection refused
  0 alive, 1 dead
  [1]
  $ sari build --debug --jobs 4 hello.sari -o counted4 && SARI_RC_STATS=1 ./counted4 a b
  hello, a
  hello, b
  sari: 7 allocated, 0 reused, 2 dups, 7 drops

With `--emit-c` the one-file C stays in OUT.c and the units in OUT.units.

  $ sari build --emit-c --jobs 4 hello.sari -o split && cmp split.c kept.c && ls split.units
  owner.c
  owner.o
  runtime.h
  unit1.c
  unit1.o
  unit2.c
  unit2.o
  unit3.c
  unit3.o

`--jobs` takes a positive integer.

  $ for jobs in 0 -1 x 0x4 ''; do sari build --jobs "$jobs" hello.sari; echo $?; done
  sari: --jobs needs a positive integer
  2
  sari: --jobs needs a positive integer
  2
  sari: --jobs needs a positive integer
  2
  sari: --jobs needs a positive integer
  2
  sari: --jobs needs a positive integer
  2
  $ sari build hello.sari --jobs
  sari: --jobs needs a positive integer
  [2]

When the C compiler fails on one unit, sari starts no other, waits for
those still running, removes every temporary file and fails as with one
file. This wrapper fails on unit1.c and takes a second on owner.c.

  $ mkdir tmp
  $ cat > slow-cc <<'SH'
  > case "$*" in
  > *unit1.c*) echo failed >> log; exit 1 ;;
  > *owner.c*) echo started >> log; sleep 1; echo finished >> log ;;
  > esac
  > exec cc "$@"
  > SH
  $ TMPDIR=$PWD/tmp CC="sh $PWD/slow-cc" sari build --jobs 4 hello.sari -o none
  sari: internal error: the C compiler failed on the generated code
  [2]
  $ sort log; ls -A tmp; test -e none || echo no executable
  failed
  finished
  started
  no executable

A signal stops the compilers, removes the temporary files and ends sari
with the same signal. Each compiler runs in its own session, and stopping
it stops what it started: this wrapper does not exec its `sleep`.

  $ cat > stuck-cc <<'SH'
  > echo $$ >> pids
  > sleep 30 &
  > echo $! >> pids
  > wait
  > SH
  $ TMPDIR=$PWD/tmp CC="sh $PWD/stuck-cc" sari build --jobs 4 hello.sari -o none &
  $ while [ "$(cat pids 2> /dev/null | wc -l)" -lt 4 ]; do sleep 0.1; done
  $ kill -TERM $!; { wait $!; } 2> /dev/null; echo $?
  143
  $ ls -A tmp; for pid in $(cat pids); do kill -0 $pid 2> /dev/null && echo alive; done; true

So it does with one C file.

  $ rm pids
  $ TMPDIR=$PWD/tmp CC="sh $PWD/stuck-cc" sari build hello.sari -o none &
  $ while [ "$(cat pids 2> /dev/null | wc -l)" -lt 2 ]; do sleep 0.1; done
  $ kill -HUP $!; { wait $!; } 2> /dev/null; echo $?
  129
  $ ls -A tmp; for pid in $(cat pids); do kill -0 $pid 2> /dev/null && echo alive; done; true

A signal ignored when sari starts, as under nohup, stays ignored: the build
goes on. This wrapper waits for the file go before compiling.

  $ cat > waiting-cc <<'SH'
  > echo $$ >> waiting
  > while [ ! -e go ]; do sleep 0.05; done
  > exec cc "$@"
  > SH
  $ (trap '' HUP; exec env CC="sh $PWD/waiting-cc" sari build --jobs 4 hello.sari -o hupped) &
  $ while [ ! -s waiting ]; do sleep 0.1; done
  $ kill -HUP $!; sleep 0.2; touch go; wait $!; ./hupped h
  hello, h

A job count far above the number of units costs nothing.

  $ sari build --jobs 1000000000 hello.sari -o many && ./many m
  hello, m
