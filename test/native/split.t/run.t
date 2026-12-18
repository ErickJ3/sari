`voxi build` writes a program as one C file. VOXI_UNITS=N, a setting for
tests and benchmarks that `voxi --help` leaves out, splits it into C units
that compile one after another and link: runtime.h, which every unit
includes, owner.c, the runtime's state, and at most N units of generated
code. --emit-c keeps them in OUT.units, next to the one-file OUT.c.

  $ voxi build --emit-c main.voxi -o one && ls
  Far.voxi
  main.voxi
  net.voxi
  one
  one.c
  $ VOXI_UNITS=1000 voxi build --debug --emit-c main.voxi -o split
  $ ls split.units | grep -c 'unit.*\.c$'
  12

The split program prints the same and, in a debug build, counts the same
allocations, reuses, dups and drops.

  $ voxi build --debug main.voxi -o one
  $ VOXI_RC_STATS=1 ./one
  6 13
  385 385
  False True
  421 3145706
  421
  voxi: 117 allocated, 72 reused, 74 dups, 179 drops
  $ VOXI_RC_STATS=1 ./split
  6 13
  385 385
  False True
  421 3145706
  421
  voxi: 117 allocated, 72 reused, 74 dups, 179 drops
  $ VOXI_UNITS=4 voxi build main.voxi -o four && ./four
  6 13
  385 385
  False True
  421 3145706
  421

With a unit allowed for every group of functions, each group gets its
own. `unit` names the file that defines a function.

  $ unit() { grep -lE "^(static )?[a-zA-Z0-9_]+ $1\(.*\) \{\$" split.units/unit*.c; }
  $ main=$(unit 'g[0-9]+_main_main')

The closure that Far.offset builds has its code in the same unit. main
calls it from another unit, and List.map from owner.c.

  $ offset=$(unit 'g[0-9]+_Far_offset')
  $ code=$(grep -o 'vx_closure_new([a-z0-9_]*' $offset | cut -d'(' -f2)
  $ test "$(unit $code)" = $offset && test $offset != $main && echo ok
  ok

Far.even and Far.odd call each other in tail position: a recursive group,
in one unit. Their pending tail calls, a million of them, run in main's.

  $ even=$(unit 'g[0-9]+_Far_even')
  $ test $even = "$(unit 'g[0-9]+_Far_odd')" && test $even != $main && echo ok
  ok

Far.weight and Far.both call each other, in one unit. Far.mirror, in
another, reuses in place the cells of the trees that main's unit built.

  $ test "$(unit 'g[0-9]+_Far_weight')" = "$(unit 'g[0-9]+_Far_both')" && echo ok
  ok
  $ test "$(unit 'g[0-9]+_Far_mirror')" != $main && echo ok
  ok

The constant Far.table has one unit that keeps its value and defines its
getter; main's unit declares the getter and calls it twice, and the
counts above show it built once.

  $ grep -l '_Far_table_value;' split.units/*.c | wc -l | tr -d ' '
  1
  $ grep -l '^V caf_g[0-9]*_Far_table(void);' split.units/*.c | wc -l | tr -d ' '
  2

A program whose main uses Net links libcurl. The curl adapter goes into
owner.c with the rest of the runtime, and the units only call it.

  $ VOXI_UNITS=4 voxi build --emit-c net.voxi -o net
  $ grep -l '^VX_DEF V vx_net_get(V url) {' net.units/*.c
  net.units/owner.c
  $ grep -l 'vx_net_get' net.units/unit*.c | wc -l | tr -d ' '
  1
  $ ./net
  Refused connection refused
  $ VOXI_UNITS=4 voxi build net.voxi -o built && ./built
  Refused connection refused

A later build with fewer units clears the units an earlier one left, and
refuses to clear a directory holding files voxi did not write.

  $ VOXI_UNITS=1 voxi build --emit-c net.voxi -o net && ls net.units
  owner.c
  owner.o
  runtime.h
  unit1.c
  unit1.o
  $ touch net.units/notes.txt
  $ VOXI_UNITS=1 voxi build --emit-c net.voxi -o net
  voxi: net.units holds files voxi did not write
  [1]
