A file belongs to the package of the nearest voxi.pkg above it. Its imports
and path dependencies resolve from that package root, wherever the file sits
and wherever voxi runs from.

  $ mkdir -p shop/Geometry money elsewhere
  $ printf 'package Shop\nrequire Money path "../money"\n' > shop/voxi.pkg
  $ printf 'package Money\n' > money/voxi.pkg
  $ printf 'cents : Int -> Int\ncents n = n * 100\n' > money/Money.voxi
  $ printf 'side : Int\nside = 3\n' > shop/Geometry/Area.voxi
  $ cat > shop/Geometry/Shapes.voxi <<VOXI
  > use Geometry.Area, Money
  > 
  > price : Int
  > price = Money.cents Geometry.Area.side
  > 
  > label : Text
  > label = Geometry.Area.side
  > VOXI

The nested file sees its sibling as Geometry.Area and the path dependency
Money, from the package root, from inside the nested directory and from
another directory.

  $ voxi check shop/Geometry/Shapes.voxi
  shop/Geometry/Shapes.voxi:7:9: expected Text, found Int
  shop/Geometry/Shapes.voxi:6:9: note: label declares this result type
  [1]
  $ (cd shop/Geometry && voxi check Shapes.voxi)
  Shapes.voxi:7:9: expected Text, found Int
  Shapes.voxi:6:9: note: label declares this result type
  [1]
  $ (cd elsewhere && voxi check ../shop/Geometry/Shapes.voxi)
  ../shop/Geometry/Shapes.voxi:7:9: expected Text, found Int
  ../shop/Geometry/Shapes.voxi:6:9: note: label declares this result type
  [1]

A file belongs to the package it physically lives in. Through a symbolic link
to the nested directory or to the whole package, the search climbs the real
parents and finds the same root; messages keep the path as written, and a
module outside the written path is shown by its real path.

  $ ln -s shop/Geometry geometry && ln -s shop shortcut
  $ voxi check geometry/Shapes.voxi
  geometry/Shapes.voxi:7:9: expected Text, found Int
  geometry/Shapes.voxi:6:9: note: label declares this result type
  [1]
  $ voxi check shortcut/Geometry/Shapes.voxi
  shortcut/Geometry/Shapes.voxi:7:9: expected Text, found Int
  shortcut/Geometry/Shapes.voxi:6:9: note: label declares this result type
  [1]
  $ printf 'side : Int\nside = "3"\n' > shop/Geometry/Area.voxi
  $ voxi check geometry/Shapes.voxi 2>&1 | grep Area | sed "s|$(pwd -P)|ROOT|"
  ROOT/shop/Geometry/Area.voxi:2:8: expected Int, found Text
  ROOT/shop/Geometry/Area.voxi:1:8: note: side declares this result type
  $ voxi check shortcut/Geometry/Shapes.voxi 2>&1 | grep Area
  shortcut/Geometry/Area.voxi:2:8: expected Int, found Text
  shortcut/Geometry/Area.voxi:1:8: note: side declares this result type
  $ printf 'side : Int\nside = 3\n' > shop/Geometry/Area.voxi

The nested file is the module Geometry.Shapes of the package, so a sibling
that uses it closes a cycle with the file given to the compiler.

  $ printf 'use Geometry.Shapes\n\nside : Int\nside = 3\n' > shop/Geometry/Area.voxi
  $ voxi check shop/Geometry/Shapes.voxi 2>&1 | grep cycle
  shop/Geometry/Area.voxi:1:5: import cycle: Geometry.Shapes -> Geometry.Area -> Geometry.Shapes
  $ voxi check geometry/Shapes.voxi 2>&1 | grep cycle | sed "s|$(pwd -P)|ROOT|"
  ROOT/shop/Geometry/Area.voxi:1:5: import cycle: Geometry.Shapes -> Geometry.Area -> Geometry.Shapes
  $ printf 'side : Int\nside = 3\n' > shop/Geometry/Area.voxi

A file under a directory without voxi.pkg is a standalone program: its
imports resolve beside it, as before.

  $ mkdir -p loose/Inner
  $ printf 'name : Text\nname = "helper"\n' > loose/Inner/Helper.voxi
  $ printf 'use Helper\n\nmain : Console => List Text -> ()\nmain _ = Console.print Helper.name\n' > loose/Inner/main.voxi
  $ voxi run loose/Inner/main.voxi
  helper

A package nested in another is its own root, and stops the search: the outer
package's modules are not reachable from it.

  $ mkdir shop/tools
  $ printf 'package Tools\n' > shop/tools/voxi.pkg
  $ printf 'use Geometry.Area\n\nmain : Console => List Text -> ()\nmain _ = Console.print "{Geometry.Area.side}"\n' > shop/tools/main.voxi
  $ voxi check shop/tools/main.voxi
  shop/tools/main.voxi:1:5: unknown module Geometry.Area
  [1]
