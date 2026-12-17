Outside a `--debug` build, the runtime puts each freed cell of up to 16
words on the free list of its size, and the next cell of that size takes
it, whatever its kind. `recycle.c` frees a cell, then allocates one of the
same size through the runtime pasted into a build: a list cell and a
closure without captures take 4 words, a float and a boxed int 3.

  $ voxi build --emit-c unit.voxi -o unit
  $ cc -w -DUNIT='"unit.c"' recycle.c -o recycle
  $ ./recycle
  list cell, then closure: same cell
  float, then boxed int: same cell

A `--debug` build poisons freed cells and never hands them out again.

  $ voxi build --emit-c --debug unit.voxi -o debug
  $ cc -w -DUNIT='"debug.c"' recycle.c -o recycle
  $ ./recycle
  list cell, then closure: another cell
  float, then boxed int: another cell
