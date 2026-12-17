The second call consumes the partial application, so the captured
separator is unique there and grows in place.

  $ voxi build --debug partial.voxi -o partial && VOXI_RC_STATS=1 ./partial
  a-1b
  c-1d
  voxi: 5 allocated, 1 reused, 2 dups, 6 drops
