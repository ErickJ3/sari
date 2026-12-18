`bump` owns its stack, so each of the three cells it rebuilds is reused.

  $ sari build --debug reuse.sari -o reuse && SARI_RC_STATS=1 ./reuse
  9
  sari: 4 allocated, 3 reused, 0 dups, 4 drops
