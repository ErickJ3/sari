`sum` takes and returns its `Float` as a C double, so its loop allocates
nothing: the one Float boxed is the result shown, then the text printed.

  $ sari build --debug floats.sari -o floats && SARI_RC_STATS=1 ./floats
  2000.0
  sari: 2 allocated, 0 reused, 0 dups, 2 drops
