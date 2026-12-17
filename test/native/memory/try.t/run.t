On `Nothing`, `try` returns from `greet` early and drops `greeting`.

  $ voxi build --debug try.voxi -o try && VOXI_RC_STATS=1 ./try
  2 4
  none
  voxi: 6 allocated, 1 reused, 0 dups, 6 drops
