Float.fixed returns text that its C adapter allocates; the wrapper copies it
into a Text and frees the buffer. count.h counts the blocks still taken from
malloc at exit: a thousand calls leave as many as one call does.

  $ CC="cc -include $PWD/count.h" sari build owned.sari -o counted
  $ ./counted 1
  5
  blocks: 4
  $ ./counted 1000
  6893
  blocks: 4

An adapter that cannot allocate its result aborts the run like any other
allocation failure. 1000.000 takes 8 bytes.

  $ FAIL_SIZE=8 ./counted 1000
  sari: out of memory
  blocks: 4
  [2]

The Text values themselves are all dropped: one call or a thousand leave the
same 3 cells live.

  $ sari build --debug owned.sari -o debug
  $ SARI_RC_STATS=1 ./debug 1
  5
  sari: 7 allocated, 1 reused, 0 dups, 4 drops
  $ SARI_RC_STATS=1 ./debug 1000
  6893
  sari: 1006 allocated, 1 reused, 0 dups, 1003 drops

Env.get borrows the name and returns the value in a buffer that its C
adapter allocates, or no buffer when the variable is unset. Every path
frees what it takes: a thousand lookups of a set, an empty, an unset and a
non-UTF-8 variable, a name with = and a name with a zero byte leave as many
blocks as one lookup does.

  $ export SARI_SET=abc SARI_EMPTY= SARI_BAD=$(printf 'a\377')
  $ CC="cc -include $PWD/count.h" sari build env.sari -o env
  $ env -u SARI_UNSET ./env 1 SARI_SET SARI_EMPTY SARI_UNSET SARI_BAD SARI_SET=x
  SARI_SET: 4
  SARI_EMPTY: 1
  SARI_UNSET: 0
  SARI_BAD: 0
  SARI_SET=x: 0
  zero byte: 0
  blocks: 10
  $ env -u SARI_UNSET ./env 1000 SARI_SET SARI_EMPTY SARI_UNSET SARI_BAD SARI_SET=x
  SARI_SET: 4000
  SARI_EMPTY: 1000
  SARI_UNSET: 0
  SARI_BAD: 0
  SARI_SET=x: 0
  zero byte: 0
  blocks: 10

The adapter cannot copy the name (SARI_SET and its zero byte take 9 bytes),
the value abc (3 bytes) or the empty value (1 byte): the run aborts like any
other allocation failure.

  $ FAIL_SIZE=9 ./env 1 SARI_SET
  sari: out of memory
  blocks: 5
  [2]
  $ FAIL_SIZE=3 ./env 1 SARI_SET
  sari: out of memory
  blocks: 5
  [2]
  $ FAIL_SIZE=1 ./env 1 SARI_EMPTY
  sari: out of memory
  blocks: 5
  [2]

The interpreter gives the same sizes.

  $ env -u SARI_UNSET sari run env.sari 1000 SARI_SET SARI_EMPTY SARI_UNSET SARI_BAD SARI_SET=x
  SARI_SET: 4000
  SARI_EMPTY: 1000
  SARI_UNSET: 0
  SARI_BAD: 0
  SARI_SET=x: 0
  zero byte: 0
