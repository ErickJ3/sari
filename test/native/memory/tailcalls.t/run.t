`sum` borrows the stack: matching a cell reads its tail without a
reference of its own, so the walk costs no dup, and `main` frees the
stack afterwards with one drop per cell.

  $ sari build --debug tailcalls.sari -o tailcalls && SARI_RC_STATS=1 ./tailcalls
  500500
  sari: 1001 allocated, 0 reused, 0 dups, 1001 drops
