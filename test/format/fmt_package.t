`sari fmt --check DIR` checks every source of the package of DIR, the same
sorted list that `sari check DIR` reads, and `sari fmt --write` rewrites files
in place. Nested packages, hidden entries and the package cache are never
formatted.

  $ mkdir -p shop/Geometry shop/tools shop/.hidden outside
  $ printf 'package Shop\n' > shop/sari.pkg
  $ printf 'main : List Text -> ()\nmain _ = ()\n' > shop/main.sari
  $ printf 'side : Int\nside = 1+2\n' > shop/Geometry/Area.sari
  $ printf 'width : Int\nwidth = 1+2\n' > shop/Locked.sari
  $ printf 'f x = x == 1 == 2\n' > shop/Broken.sari
  $ printf 'package Tools\n' > shop/tools/sari.pkg
  $ printf 'tool : Int\ntool = 1+2\n' > shop/tools/Tool.sari
  $ printf 'hidden : Int\nhidden = 1+2\n' > shop/.hidden/Hidden.sari
  $ printf 'outside : Int\noutside = 1+2\n' > outside/Outside.sari
  $ ln -s ../outside/Outside.sari shop/Linked.sari
  $ export SARI_CACHE=$PWD/shop/cache
  $ mkdir -p shop/cache/git && cp shop/tools/Tool.sari shop/cache/git/
  $ chmod 755 shop/Geometry/Area.sari
  $ chmod 444 shop/Locked.sari

--check lists every file that is not formatted, reading through a symbolic
link, and reports a file that does not parse.

  $ sari fmt --check shop
  shop/Broken.sari:1:14: comparisons do not chain
  shop/Geometry/Area.sari: not formatted, run sari fmt --write
  shop/Linked.sari: not formatted, run sari fmt --write
  shop/Locked.sari: not formatted, run sari fmt --write
  [1]
  $ sari fmt --check shop/Geometry > from-subdirectory 2>&1
  [1]
  $ sari fmt --check shop 2>&1 | diff - from-subdirectory

--write replaces each changed file and keeps its mode. It refuses a file that
does not parse, a read-only file and a symbolic link, which a rename would turn
into a copy, and reports each of them. Files that do not change keep their
modification time.

  $ find shop outside -type f -exec touch -t 200001010000 {} +
  $ touch -t 200001010001 stamp
  $ sari fmt --write shop
  shop/Broken.sari:1:14: comparisons do not chain
  shop/Linked.sari: skipped, symbolic link
  shop/Locked.sari: skipped, Permission denied
  [1]
  $ find shop outside -type f -newer stamp
  shop/Geometry/Area.sari
  $ cat shop/Geometry/Area.sari
  side : Int
  side = 1 + 2
  $ ls -l shop/Geometry/Area.sari | cut -c1-10
  -rwxr-xr-x
  $ ls -l shop/Locked.sari | cut -c1-10
  -r--r--r--
  $ cat shop/Locked.sari shop/Broken.sari outside/Outside.sari
  width : Int
  width = 1+2
  f x = x == 1 == 2
  outside : Int
  outside = 1+2
  $ ls -A shop shop/Geometry
  shop:
  .hidden
  Broken.sari
  Geometry
  Linked.sari
  Locked.sari
  cache
  main.sari
  sari.pkg
  tools
  
  shop/Geometry:
  Area.sari

A second pass changes nothing: the same files are skipped, and no content or
modification time moves.

  $ find shop outside -type f -exec cksum {} + | sort > before
  $ touch -t 200001010000 shop/Geometry/Area.sari
  $ sari fmt --write shop
  shop/Broken.sari:1:14: comparisons do not chain
  shop/Linked.sari: skipped, symbolic link
  shop/Locked.sari: skipped, Permission denied
  [1]
  $ find shop outside -type f -newer stamp
  $ find shop outside -type f -exec cksum {} + | sort | diff before -

Once the skipped files are fixed, --write formats the rest and --check passes.

  $ chmod 644 shop/Locked.sari
  $ printf 'f x = x == 1\n' > shop/Broken.sari
  $ rm shop/Linked.sari
  $ sari fmt --write shop
  $ sari fmt --check shop
  $ cat shop/Locked.sari
  width : Int
  width = 1 + 2
  $ cat shop/tools/Tool.sari shop/cache/git/Tool.sari shop/.hidden/Hidden.sari
  tool : Int
  tool = 1+2
  tool : Int
  tool = 1+2
  hidden : Int
  hidden = 1+2

--write and --check also take a single file, which needs no package.

  $ sari fmt --check outside/Outside.sari
  outside/Outside.sari: not formatted, run sari fmt --write
  [1]
  $ sari fmt --write outside/Outside.sari
  $ sari fmt --check outside/Outside.sari
  $ cat outside/Outside.sari
  outside : Int
  outside = 1 + 2

A directory outside any package and a file that does not exist are errors.

  $ sari fmt --check outside
  sari: outside is not inside a package
  [1]
  $ sari fmt --write missing.sari
  sari: missing.sari: No such file or directory
  [1]
