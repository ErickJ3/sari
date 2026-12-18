A cell header keeps its tag and its field count in 16 bits each, and the
tags from 65531 up mark closures, boxed Ints, Floats, Texts and Bytes. The
native backend stops on a program whose cells do not fit, before any C is
written.

A type may have more constructors, as long as those with fields are among
the first 65531: the others are immediates.

  $ constructors() {
  >   echo "type Big"
  >   awk -v n=$1 -v last="$2" 'BEGIN {
  >     print "  = C0 Int"
  >     for (i = 1; i < n - 1; i++) print "  | C" i " Int"
  >     print "  | C" n - 1 last
  >   }'
  >   printf '\nmain : List Text -> ()\nmain _ =\n  when C0 1 is\n    C0 _ -> ()\n    _ -> ()\n'
  > }
  $ constructors 65531 " Int" > fits.sari
  $ sari build --emit-ir fits.sari > /dev/null
  $ constructors 65532 "" > nullary.sari
  $ sari build --emit-ir nullary.sari > /dev/null
  $ constructors 65532 " Int" > big.sari
  $ sari build big.sari
  sari: the native backend cannot build big.sari: type big.Big has 65532 constructors; one with fields must be among the first 65531
  [1]
  $ test -e big || test -e big.c || echo "nothing written"
  nothing written

A constructor, tuple, handler or closure holds at most 65535 values.

  $ fields() {
  >   printf 'type Wide = Wide'
  >   awk -v n=$1 'BEGIN { for (i = 0; i < n; i++) printf " Int" }'
  >   printf '\n\nmain : List Text -> ()\nmain _ =\n  when Wide'
  >   awk -v n=$1 'BEGIN { for (i = 0; i < n; i++) printf " 0" }'
  >   printf ' is\n    _ -> ()\n'
  > }
  $ fields 65535 > fits.sari
  $ sari build --emit-ir fits.sari > /dev/null
  $ fields 65536 > wide.sari
  $ sari build --emit-c wide.sari
  sari: the native backend cannot build wide.sari: constructor wide.Wide has 65536 fields; a cell holds at most 65535
  [1]
  $ test -e wide.c || echo "no C file"
  no C file
  $ { printf 'main : List Text -> ()\nmain _ =\n  when (0'
  >   awk 'BEGIN { for (i = 1; i < 65536; i++) printf ", 0" }'
  >   printf ') is\n    _ -> ()\n'; } > tuple.sari
  $ sari build --emit-rc tuple.sari
  sari: the native backend cannot build tuple.sari: g1_tuple_main builds a cell of 65536 values; a cell holds at most 65535
  [1]
