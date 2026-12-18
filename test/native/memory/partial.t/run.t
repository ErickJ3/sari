Both calls of the partial application `dash` know its function, so they
run the body of `join` inline and the partial application is never built.
The second call holds the last reference to the separator, so it is unique
there and grows in place.

  $ voxi build --debug partial.voxi -o partial && VOXI_RC_STATS=1 ./partial
  a-1b
  c-1d
  voxi: 4 allocated, 1 reused, 1 dups, 5 drops
