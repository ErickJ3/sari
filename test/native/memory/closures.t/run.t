Both calls of `label` know its code, so they run its body inline and the
closure is never built: the first call dups the heap text `suffix`, the
second takes it.

  $ sari build --debug closures.sari -o closures && SARI_RC_STATS=1 ./closures
  a42
  b42
  sari: 3 allocated, 0 reused, 1 dups, 4 drops
