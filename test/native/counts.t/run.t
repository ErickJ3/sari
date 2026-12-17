With `VOXI_RC_STATS` a `--debug` executable prints how many cells it
allocated and reused, and how many dups and drops it performed on heap
cells. Ints, static texts and closures without captures are never counted,
so the counts depend only on the program and its arguments.

Only the interpolated text is on the heap; the Int is not.

  $ voxi build --debug ints.voxi -o ints && VOXI_RC_STATS=1 ./ints
  49
  voxi: 1 allocated, 0 reused, 0 dups, 1 drops

`List.map` reuses each cell of the list it owns, and `List.fold` frees
them as it walks: a cell handed on whole is neither dup'd nor dropped.

  $ voxi build --debug reuse.voxi -o reuse && VOXI_RC_STATS=1 ./reuse
  9
  voxi: 4 allocated, 3 reused, 0 dups, 1 drops

A heap text stored twice in a record is dup'd for the second reference,
and once more when `show` reads the first field; the second field takes the
record's own reference as the record goes away.

  $ voxi build --debug shared.voxi -o shared && VOXI_RC_STATS=1 ./shared
  42 42
  voxi: 3 allocated, 0 reused, 2 dups, 5 drops

The counts are the same on every run.

  $ VOXI_RC_STATS=1 ./shared 2>&1 >/dev/null
  voxi: 3 allocated, 0 reused, 2 dups, 5 drops
