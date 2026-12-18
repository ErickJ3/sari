On `Nothing`, `try` returns from `greet` early and drops `greeting`.

  $ sari build --debug try.sari -o try && SARI_RC_STATS=1 ./try
  2 4
  none
  sari: 6 allocated, 1 reused, 0 dups, 6 drops
