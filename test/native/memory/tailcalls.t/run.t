Matching a cell dups its tail and freeing the cell drops it again, so the
walk costs one dup and two drops per cell besides the last.

  $ voxi build --debug tailcalls.voxi -o tailcalls && VOXI_RC_STATS=1 ./tailcalls
  500500
  voxi: 1001 allocated, 0 reused, 999 dups, 2000 drops
