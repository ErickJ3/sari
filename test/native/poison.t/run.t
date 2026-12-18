A `--debug` executable poisons every cell it frees and never hands the
memory back to malloc, so a stale pointer always reaches a cell marked
freed. `freed.c` frees a list cell, then uses it once more through the
runtime pasted into a debug build: a dup, a drop or a field read of the
freed cell aborts with exit status 4.

  $ sari build --emit-c --debug unit.sari -o unit
  $ cc -w freed.c -o freed

  $ ./freed
  $ ./freed dup
  sari: internal error: dup of a freed object
  [4]
  $ ./freed drop
  sari: internal error: drop of a freed object
  [4]
  $ ./freed read
  sari: internal error: field read of a freed object
  [4]

Freeing a cell drops its fields, and a field that was already freed is
caught there too.

  $ ./freed child
  sari: internal error: drop of a freed object
  [4]
