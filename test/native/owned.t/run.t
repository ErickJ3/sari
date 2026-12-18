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
