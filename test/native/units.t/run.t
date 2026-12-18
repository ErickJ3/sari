The runtime is pasted into the C file of a program as two parts: runtime.h,
which every C unit includes, and owner.c, which exactly one unit compiles
and which defines the state the units share. Here the owner and a unit that
includes only runtime.h compile to two objects that link into one program,
under the configuration `voxi build` writes before the runtime.

  $ voxi build --emit-c hello.voxi -o hello
  $ sed '/^#define VX_SINGLE_UNIT/,$d' hello.c > config.h
  $ cat config.h ../../../runtime/runtime.h > shared.h
  $ (echo '#include "shared.h"'; cat ../../../runtime/owner.c) > owner.c
  $ cc -std=c11 -O2 -w -c owner.c && cc -std=c11 -O2 -w -c consumer.c
  $ cc owner.o consumer.o -o two -lm -pthread && ./two
  500500

The consumer sums the list through a tail call that the owner's
List.fold runs, so the two units read the same pending call.

A second owner defines the shared state twice, and the link fails.

  $ cc owner.o owner.o consumer.o -o twice -lm -pthread 2> /dev/null
  [1]

Units must share the configuration too. A consumer whose VX_MAX_ARGS,
VX_CONSTANTS or standard tag differs from the owner's would read the shared
state in another shape, so the link fails.

  $ mismatch() {
  >   mkdir $1
  >   sed "s/^#define $1 .*/#define $1 $2/" config.h |
  >     cat - ../../../runtime/runtime.h > $1/shared.h
  >   cp consumer.c $1 && cc -std=c11 -O2 -w -c $1/consumer.c -o $1/consumer.o
  >   cc owner.o $1/consumer.o -o $1/two -lm -pthread 2> /dev/null
  > }
  $ mismatch VX_MAX_ARGS 8
  [1]
  $ mismatch VX_CONSTANTS 1
  [1]
  $ mismatch VX_TAG_JUST 2
  [1]

The debug configuration shares the counters too: cells allocated in one
unit and freed in the other balance, and none leaks.

  $ voxi build --debug --emit-c hello.voxi -o hello
  $ sed '/^#define VX_SINGLE_UNIT/,$d' hello.c > config.h
  $ cat config.h ../../../runtime/runtime.h > shared.h
  $ cc -std=c11 -O1 -w -c owner.c && cc -std=c11 -O1 -w -c consumer.c
  $ cc owner.o consumer.o -o two -lm -pthread && VOXI_RC_STATS=1 ./two
  500500
  voxi: 1001 allocated, 0 reused, 0 dups, 1 drops
