`right` reads a field and lets its pair go. The first call shares the pair
with `main`, so the field is dup'd and the pair only loses an owner; the
second call holds the last reference, so the pair is freed and its other
field dropped, and `right` keeps the field without a dup.

  $ sari build --debug taken.sari -o taken && SARI_RC_STATS=1 ./taken
  4
  4
  sari: 3 allocated, 0 reused, 2 dups, 5 drops
