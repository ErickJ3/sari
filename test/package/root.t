A file belongs to the package of the nearest sari.pkg above it. Its imports
and path dependencies resolve from that package root, wherever the file sits
and wherever sari runs from.

  $ mkdir -p shop/Geometry money elsewhere
  $ printf 'package Shop\nrequire Money path "../money"\n' > shop/sari.pkg
  $ printf 'package Money\n' > money/sari.pkg
  $ printf 'cents : Int -> Int\ncents n = n * 100\n' > money/Money.sari
  $ printf 'side : Int\nside = 3\n' > shop/Geometry/Area.sari
  $ cat > shop/Geometry/Shapes.sari <<SARI
  > use Geometry.Area, Money
  > 
  > price : Int
  > price = Money.cents Geometry.Area.side
  > 
  > label : Text
  > label = Geometry.Area.side
  > SARI

The nested file sees its sibling as Geometry.Area and the path dependency
Money, from the package root, from inside the nested directory and from
another directory.

  $ sari check shop/Geometry/Shapes.sari
  shop/Geometry/Shapes.sari:7:9: expected Text, found Int
  shop/Geometry/Shapes.sari:6:9: note: label declares this result type
  [1]
  $ (cd shop/Geometry && sari check Shapes.sari)
  Shapes.sari:7:9: expected Text, found Int
  Shapes.sari:6:9: note: label declares this result type
  [1]
  $ (cd elsewhere && sari check ../shop/Geometry/Shapes.sari)
  ../shop/Geometry/Shapes.sari:7:9: expected Text, found Int
  ../shop/Geometry/Shapes.sari:6:9: note: label declares this result type
  [1]

A file belongs to the package it physically lives in. Through a symbolic link
to the nested directory or to the whole package, the search climbs the real
parents and finds the same root; messages keep the path as written, and a
module outside the written path is shown by its real path.

  $ ln -s shop/Geometry geometry && ln -s shop shortcut
  $ sari check geometry/Shapes.sari
  geometry/Shapes.sari:7:9: expected Text, found Int
  geometry/Shapes.sari:6:9: note: label declares this result type
  [1]
  $ sari check shortcut/Geometry/Shapes.sari
  shortcut/Geometry/Shapes.sari:7:9: expected Text, found Int
  shortcut/Geometry/Shapes.sari:6:9: note: label declares this result type
  [1]
  $ printf 'side : Int\nside = "3"\n' > shop/Geometry/Area.sari
  $ sari check geometry/Shapes.sari 2>&1 | grep Area | sed "s|$(pwd -P)|ROOT|"
  ROOT/shop/Geometry/Area.sari:2:8: expected Int, found Text
  ROOT/shop/Geometry/Area.sari:1:8: note: side declares this result type
  $ sari check shortcut/Geometry/Shapes.sari 2>&1 | grep Area
  shortcut/Geometry/Area.sari:2:8: expected Int, found Text
  shortcut/Geometry/Area.sari:1:8: note: side declares this result type
  $ printf 'side : Int\nside = 3\n' > shop/Geometry/Area.sari

The nested file is the module Geometry.Shapes of the package, so a sibling
that uses it closes a cycle with the file given to the compiler.

  $ printf 'use Geometry.Shapes\n\nside : Int\nside = 3\n' > shop/Geometry/Area.sari
  $ sari check shop/Geometry/Shapes.sari 2>&1 | grep cycle
  shop/Geometry/Area.sari:1:5: import cycle: Geometry.Shapes -> Geometry.Area -> Geometry.Shapes
  $ sari check geometry/Shapes.sari 2>&1 | grep cycle | sed "s|$(pwd -P)|ROOT|"
  ROOT/shop/Geometry/Area.sari:1:5: import cycle: Geometry.Shapes -> Geometry.Area -> Geometry.Shapes
  $ printf 'side : Int\nside = 3\n' > shop/Geometry/Area.sari

A file under a directory without sari.pkg is a standalone program: its
imports resolve beside it, as before.

  $ mkdir -p loose/Inner
  $ printf 'name : Text\nname = "helper"\n' > loose/Inner/Helper.sari
  $ printf 'use Helper\n\nmain : Console => List Text -> ()\nmain _ = Console.print Helper.name\n' > loose/Inner/main.sari
  $ sari run loose/Inner/main.sari
  helper

A package nested in another is its own root, and stops the search: the outer
package's modules are not reachable from it.

  $ mkdir shop/tools
  $ printf 'package Tools\n' > shop/tools/sari.pkg
  $ printf 'use Geometry.Area\n\nmain : Console => List Text -> ()\nmain _ = Console.print "{Geometry.Area.side}"\n' > shop/tools/main.sari
  $ sari check shop/tools/main.sari
  shop/tools/main.sari:1:5: unknown module Geometry.Area
  [1]
