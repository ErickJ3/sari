`bump` owns its stack, so each of the three cells it rebuilds is reused.

  $ voxi build --debug reuse.voxi -o reuse && VOXI_RC_STATS=1 ./reuse
  9
  voxi: 4 allocated, 3 reused, 0 dups, 4 drops
