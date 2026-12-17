The arithmetic of each step of `sum` runs on doubles: only the new `total`
passed to the next step is boxed, one cell per step instead of three, and
the text printed is the last cell.

  $ voxi build --debug floats.voxi -o floats && VOXI_RC_STATS=1 ./floats
  2000.0
  voxi: 1001 allocated, 0 reused, 0 dups, 1001 drops
