`right` reads a field and lets its pair go. The first call shares the pair
with `main`, so the field is dup'd and the pair only loses an owner; the
second call holds the last reference, so the pair is freed and its other
field dropped, and `right` keeps the field without a dup.

  $ voxi build --debug taken.voxi -o taken && VOXI_RC_STATS=1 ./taken
  4
  4
  voxi: 3 allocated, 0 reused, 2 dups, 5 drops
