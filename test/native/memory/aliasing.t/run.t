`bump` rebuilds a stack, but `numbers` is still used after it, so no cell
can be reused and the three cells are allocated again.

  $ voxi build --debug aliasing.voxi -o aliasing && VOXI_RC_STATS=1 ./aliasing
  6 9
  voxi: 9 allocated, 0 reused, 3 dups, 12 drops
