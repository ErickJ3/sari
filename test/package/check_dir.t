sari check DIR checks every source file of the package whose root is DIR, or
of the package that encloses DIR. The sources are the .sari files under the
root, sorted by their path from it. A nested package, a hidden directory and a
symbolic link to a directory are left out.

  $ mkdir -p shop/Geometry/Solid shop/tools shop/.hidden outside
  $ printf 'package Shop\n' > shop/sari.pkg
  $ printf 'side : Int\nside = 3\n' > shop/Geometry/Area.sari
  $ printf 'use Geometry.Area\n\nvolume : Int\nvolume = Geometry.Area.side * 3\n' > shop/Geometry/Solid/Cube.sari
  $ printf 'package Tools\n' > shop/tools/sari.pkg
  $ printf 'broken : Int\nbroken = "tools"\n' > shop/tools/Broken.sari
  $ printf 'broken : Int\nbroken = "hidden"\n' > shop/.hidden/Broken.sari
  $ printf 'broken : Int\nbroken = "outside"\n' > outside/Broken.sari
  $ ln -s ../outside shop/Linked

The package cache is left out too, when it lies inside the package.

  $ export SARI_CACHE=$PWD/shop/cache
  $ mkdir -p shop/cache/git && cp outside/Broken.sari shop/cache/git/

A helper module may define an ordinary function named main. Only main.sari at
the package root is the entry, whose main must have an entry type.

  $ printf 'main : Int -> Int\nmain n = n + 1\n' > shop/Helper.sari
  $ printf 'use Helper\n\nmain : Console => List Text -> ()\nmain _ = Console.print "{Helper.main 1}"\n' > shop/main.sari

  $ sari check shop
  $ (cd shop/Geometry/Solid && sari check .)
  $ sari check shop/Geometry

The entry still needs an entry type, and so does a helper given alone.

  $ printf 'main : Int -> Int\nmain n = n\n' > shop/main.sari
  $ sari check shop
  shop/main.sari:1:1: main must have type List Text -> () or List Text -> Int
  [1]
  $ sari check shop/Helper.sari
  shop/Helper.sari:1:1: main must have type List Text -> () or List Text -> Int
  [1]
  $ printf 'main : List Text -> ()\nmain _ = ()\n' > shop/main.sari

Errors in several modules are reported once each, in the order of their
paths, even when a module uses one that comes later, from the root and from a
subdirectory.

  $ printf 'use Zone\n\nside : Text\nside = Zone.zone\n' > shop/Geometry/Area.sari
  $ printf 'zone : Int\nzone = "zone"\n' > shop/Zone.sari
  $ printf 'volume : Int\nvolume = "cube"\n' > shop/Geometry/Solid/Cube.sari
  $ sari check shop
  shop/Geometry/Area.sari:4:8: expected Text, found Int
  shop/Geometry/Area.sari:3:8: note: side declares this result type
  shop/Geometry/Solid/Cube.sari:2:10: expected Int, found Text
  shop/Geometry/Solid/Cube.sari:1:10: note: volume declares this result type
  shop/Zone.sari:2:8: expected Int, found Text
  shop/Zone.sari:1:8: note: zone declares this result type
  [1]
  $ (cd shop/Geometry/Solid && sari check .)
  ../../Geometry/Area.sari:4:8: expected Text, found Int
  ../../Geometry/Area.sari:3:8: note: side declares this result type
  ../../Geometry/Solid/Cube.sari:2:10: expected Int, found Text
  ../../Geometry/Solid/Cube.sari:1:10: note: volume declares this result type
  ../../Zone.sari:2:8: expected Int, found Text
  ../../Zone.sari:1:8: note: zone declares this result type
  [1]

The nested package is checked on its own.

  $ sari check shop/tools
  shop/tools/Broken.sari:2:10: expected Int, found Text
  shop/tools/Broken.sari:1:10: note: broken declares this result type
  [1]

A directory outside any package is an error.

  $ sari check outside
  sari: outside is not inside a package
  [1]

An import cycle is one error, reported once: at the import that closes it on
the walk from the first source, in path order, that reaches it. Here A and B
use each other, and X, Y and Z form a ring. C beside the cycle keeps its own
error, and so does Y, which also fails to parse.

  $ mkdir ring && printf 'package Ring\n' > ring/sari.pkg
  $ printf 'use B\n\na : Int\na = B.b\n' > ring/A.sari
  $ printf 'use A\n\nb : Int\nb = A.a\n' > ring/B.sari
  $ printf 'use A\n\nc : Text\nc = A.a\n' > ring/C.sari
  $ printf 'use Y\n\nx : Int\nx = Y.y\n' > ring/X.sari
  $ printf 'use Z\n\ny : Int\ny = Z.z\n\nbroken = (\n' > ring/Y.sari
  $ printf 'use X\n\nz : Int\nz = X.x\n' > ring/Z.sari
  $ sari check ring
  ring/B.sari:1:5: import cycle: A -> B -> A
  ring/C.sari:4:5: expected Text, found Int
  ring/C.sari:3:5: note: c declares this result type
  ring/Y.sari:6:11: expected an expression, found end of file
  ring/Z.sari:1:5: import cycle: X -> Y -> Z -> X
  [1]

sari check FILE walks from FILE, so it closes the same cycle at A.

  $ sari check ring/B.sari
  ring/A.sari:1:5: import cycle: B -> A -> B
  [1]

The sources are checked together, but each still finds the cycles of its own
walk. From A, the walk closes A -> B -> C -> A at C. The walk from B closes
the same cycle, already reported, and then a second one, C -> A -> C, at the
use of C in A, which the walk from A never takes.

  $ mkdir loops && printf 'package Loops\n' > loops/sari.pkg
  $ printf 'use B\nuse C\n\na : Int\na = B.b + C.c\n' > loops/A.sari
  $ printf 'use C\n\nb : Int\nb = C.c\n' > loops/B.sari
  $ printf 'use A\n\nc : Int\nc = A.a\n' > loops/C.sari
  $ sari check loops
  loops/A.sari:2:5: import cycle: C -> A -> C
  loops/C.sari:1:5: import cycle: A -> B -> C -> A
  [1]

A field is known to a module by the sources that load it, as if each were
checked alone: B declares width, but A does not load B, so A does not know
the field.

  $ mkdir fields && printf 'package Fields\n' > fields/sari.pkg
  $ printf 'get : a -> Int\nget r = r.width\n' > fields/A.sari
  $ printf 'type Box =\n  width : Int\n\nw : Box -> Int\nw b = b.width\n' > fields/B.sari
  $ sari check fields
  fields/A.sari:2:11: unknown field width
  [1]

Within a module, errors come in the order of their positions. At the same
position, those of reading names come before those of types. S uses width:
A's program declares it, so S is told the type variable a has none, and C's
program does not, so S is also told width is unknown.

  $ mkdir order && printf 'package Order\n' > order/sari.pkg
  $ printf 'get : a -> Int\nget r = r.width\n' > order/S.sari
  $ printf 'use S\n\ntype Box =\n  width : Int\n\nw : Box -> Int\nw b = S.get b\n' > order/A.sari
  $ printf 'use S\n\nz : Int -> Int\nz n = S.get n\n' > order/C.sari
  $ sari check order
  order/S.sari:2:11: unknown field width
  order/S.sari:2:11: a has no field width
  [1]
