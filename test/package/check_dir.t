voxi check DIR checks every source file of the package whose root is DIR, or
of the package that encloses DIR. The sources are the .voxi files under the
root, sorted by their path from it. A nested package, a hidden directory and a
symbolic link to a directory are left out.

  $ mkdir -p shop/Geometry/Solid shop/tools shop/.hidden outside
  $ printf 'package Shop\n' > shop/voxi.pkg
  $ printf 'side : Int\nside = 3\n' > shop/Geometry/Area.voxi
  $ printf 'use Geometry.Area\n\nvolume : Int\nvolume = Geometry.Area.side * 3\n' > shop/Geometry/Solid/Cube.voxi
  $ printf 'package Tools\n' > shop/tools/voxi.pkg
  $ printf 'broken : Int\nbroken = "tools"\n' > shop/tools/Broken.voxi
  $ printf 'broken : Int\nbroken = "hidden"\n' > shop/.hidden/Broken.voxi
  $ printf 'broken : Int\nbroken = "outside"\n' > outside/Broken.voxi
  $ ln -s ../outside shop/Linked

The package cache is left out too, when it lies inside the package.

  $ export VOXI_CACHE=$PWD/shop/cache
  $ mkdir -p shop/cache/git && cp outside/Broken.voxi shop/cache/git/

A helper module may define an ordinary function named main. Only main.voxi at
the package root is the entry, whose main must have an entry type.

  $ printf 'main : Int -> Int\nmain n = n + 1\n' > shop/Helper.voxi
  $ printf 'use Helper\n\nmain : Console => List Text -> ()\nmain _ = Console.print "{Helper.main 1}"\n' > shop/main.voxi

  $ voxi check shop
  $ (cd shop/Geometry/Solid && voxi check .)
  $ voxi check shop/Geometry

The entry still needs an entry type, and so does a helper given alone.

  $ printf 'main : Int -> Int\nmain n = n\n' > shop/main.voxi
  $ voxi check shop
  shop/main.voxi:1:1: main must have type List Text -> () or List Text -> Int
  [1]
  $ voxi check shop/Helper.voxi
  shop/Helper.voxi:1:1: main must have type List Text -> () or List Text -> Int
  [1]
  $ printf 'main : List Text -> ()\nmain _ = ()\n' > shop/main.voxi

Errors in several modules are reported once each, in the order of their
paths, even when a module uses one that comes later, from the root and from a
subdirectory.

  $ printf 'use Zone\n\nside : Text\nside = Zone.zone\n' > shop/Geometry/Area.voxi
  $ printf 'zone : Int\nzone = "zone"\n' > shop/Zone.voxi
  $ printf 'volume : Int\nvolume = "cube"\n' > shop/Geometry/Solid/Cube.voxi
  $ voxi check shop
  shop/Geometry/Area.voxi:4:8: expected Text, found Int
  shop/Geometry/Area.voxi:3:8: note: side declares this result type
  shop/Geometry/Solid/Cube.voxi:2:10: expected Int, found Text
  shop/Geometry/Solid/Cube.voxi:1:10: note: volume declares this result type
  shop/Zone.voxi:2:8: expected Int, found Text
  shop/Zone.voxi:1:8: note: zone declares this result type
  [1]
  $ (cd shop/Geometry/Solid && voxi check .)
  ../../Geometry/Area.voxi:4:8: expected Text, found Int
  ../../Geometry/Area.voxi:3:8: note: side declares this result type
  ../../Geometry/Solid/Cube.voxi:2:10: expected Int, found Text
  ../../Geometry/Solid/Cube.voxi:1:10: note: volume declares this result type
  ../../Zone.voxi:2:8: expected Int, found Text
  ../../Zone.voxi:1:8: note: zone declares this result type
  [1]

The nested package is checked on its own.

  $ voxi check shop/tools
  shop/tools/Broken.voxi:2:10: expected Int, found Text
  shop/tools/Broken.voxi:1:10: note: broken declares this result type
  [1]

A directory outside any package is an error.

  $ voxi check outside
  voxi: outside is not inside a package
  [1]

An import cycle is one error, reported once: at the import that closes it on
the walk from the first source, in path order, that reaches it. Here A and B
use each other, and X, Y and Z form a ring. C beside the cycle keeps its own
error, and so does Y, which also fails to parse.

  $ mkdir ring && printf 'package Ring\n' > ring/voxi.pkg
  $ printf 'use B\n\na : Int\na = B.b\n' > ring/A.voxi
  $ printf 'use A\n\nb : Int\nb = A.a\n' > ring/B.voxi
  $ printf 'use A\n\nc : Text\nc = A.a\n' > ring/C.voxi
  $ printf 'use Y\n\nx : Int\nx = Y.y\n' > ring/X.voxi
  $ printf 'use Z\n\ny : Int\ny = Z.z\n\nbroken = (\n' > ring/Y.voxi
  $ printf 'use X\n\nz : Int\nz = X.x\n' > ring/Z.voxi
  $ voxi check ring
  ring/B.voxi:1:5: import cycle: A -> B -> A
  ring/C.voxi:4:5: expected Text, found Int
  ring/C.voxi:3:5: note: c declares this result type
  ring/Y.voxi:6:11: expected an expression, found end of file
  ring/Z.voxi:1:5: import cycle: X -> Y -> Z -> X
  [1]

voxi check FILE walks from FILE, so it closes the same cycle at A.

  $ voxi check ring/B.voxi
  ring/A.voxi:1:5: import cycle: B -> A -> B
  [1]

The sources are checked together, but each still finds the cycles of its own
walk. From A, the walk closes A -> B -> C -> A at C. The walk from B closes
the same cycle, already reported, and then a second one, C -> A -> C, at the
use of C in A, which the walk from A never takes.

  $ mkdir loops && printf 'package Loops\n' > loops/voxi.pkg
  $ printf 'use B\nuse C\n\na : Int\na = B.b + C.c\n' > loops/A.voxi
  $ printf 'use C\n\nb : Int\nb = C.c\n' > loops/B.voxi
  $ printf 'use A\n\nc : Int\nc = A.a\n' > loops/C.voxi
  $ voxi check loops
  loops/A.voxi:2:5: import cycle: C -> A -> C
  loops/C.voxi:1:5: import cycle: A -> B -> C -> A
  [1]

A field is known to a module by the sources that load it, as if each were
checked alone: B declares width, but A does not load B, so A does not know
the field.

  $ mkdir fields && printf 'package Fields\n' > fields/voxi.pkg
  $ printf 'get : a -> Int\nget r = r.width\n' > fields/A.voxi
  $ printf 'type Box =\n  width : Int\n\nw : Box -> Int\nw b = b.width\n' > fields/B.voxi
  $ voxi check fields
  fields/A.voxi:2:11: unknown field width
  [1]

Within a module, errors come in the order of their positions. At the same
position, those of reading names come before those of types. S uses width:
A's program declares it, so S is told the type variable a has none, and C's
program does not, so S is also told width is unknown.

  $ mkdir order && printf 'package Order\n' > order/voxi.pkg
  $ printf 'get : a -> Int\nget r = r.width\n' > order/S.voxi
  $ printf 'use S\n\ntype Box =\n  width : Int\n\nw : Box -> Int\nw b = S.get b\n' > order/A.voxi
  $ printf 'use S\n\nz : Int -> Int\nz n = S.get n\n' > order/C.voxi
  $ voxi check order
  order/S.voxi:2:11: unknown field width
  order/S.voxi:2:11: a has no field width
  [1]
