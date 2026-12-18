The real `Timer.elapsed` never goes back between two calls, in both backends.

  $ sari run steady.sari
  True True
  $ sari build --debug steady.sari -o steady
  $ ./steady
  True True

The real `Timer.sleep` returns at once for zero and a negative duration, and
waits at least as long as asked otherwise. A test never bounds how much
longer it waits: a loaded machine can wake it late.

  $ sari run sleep.sari
  True
  $ sari build --debug sleep.sari -o sleep
  $ ./sleep
  True

`sari run` never invokes a C compiler: the real handlers come with `sari`.

  $ CC=false sari run steady.sari
  True True

A handler installed with `with` shadows the real one for the statements
after it, and a function value keeps the handler of the place it was
written. A test never receives the real handler, even in a file with a
`main` that names it.

  $ sari run shadow.sari
  True 7 True
  $ sari build --debug shadow.sari -o shadow
  $ ./shadow
  True 7 True
  $ sari test shadow.sari
  ok a test gets no real handler
  1 passed, 0 failed

A context that names `Timer` while only a handler of its own is used
reports the capability as unused.

  $ sari check unused.sari
  unused.sari:1:8: unused capability Timer in the context of main
  [1]

The real handlers of `Clock` and `Timer` are static: installing them
allocates nothing. A program that names neither carries none of their C.

  $ sari build --debug sleep.sari -o sleep
  $ SARI_RC_STATS=1 ./sleep
  True
  sari: 5 allocated, 1 reused, 0 dups, 5 drops
  $ sari build --emit-c sleep.sari -o sleep > /dev/null
  $ grep -c 'sr_host_monotonic_ms(void)' sleep.c
  2
  $ sari build --emit-c plain.sari -o plain > /dev/null
  $ grep -c 'sr_host_\(wall\|monotonic\|sleep\)_ms' plain.c
  0
  [1]
