A cell is an 8-byte header, then its fields: one word per field of a
constructor, the code, the arity and one word per capture of a closure,
one word for a float or a boxed int. `recycle.c` prints the size of each
kind through the runtime pasted into a build.

Outside a `--debug` build, the runtime puts each freed cell of up to 16
words on the free list of its size, and the next cell of that size takes
it, whatever its kind. `recycle.c` then frees a cell and allocates one of
the same size: a list cell and a closure without captures take 3 words, a
float and a boxed int 2.

  $ voxi build --emit-c unit.voxi -o unit
  $ cc -w -DUNIT='"unit.c"' recycle.c -o recycle
  $ ./recycle
  constructor without fields: 1 words
  five-field constructor: 6 words
  300-field constructor: 301 words
  closure capturing 2: 5 words
  boxed int: 2 words
  float: 2 words
  list cell, then closure: same cell
  float, then boxed int: same cell

A `--debug` build poisons freed cells and never hands them out again.

  $ voxi build --emit-c --debug unit.voxi -o debug
  $ cc -w -DUNIT='"debug.c"' recycle.c -o recycle
  $ ./recycle
  constructor without fields: 1 words
  five-field constructor: 6 words
  300-field constructor: 301 words
  closure capturing 2: 5 words
  boxed int: 2 words
  float: 2 words
  list cell, then closure: another cell
  float, then boxed int: another cell
