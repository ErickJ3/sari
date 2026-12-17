The closure captures the heap text `suffix`, and each call dups it.

  $ voxi build --debug closures.voxi -o closures && VOXI_RC_STATS=1 ./closures
  a42
  b42
  voxi: 4 allocated, 0 reused, 3 dups, 7 drops
