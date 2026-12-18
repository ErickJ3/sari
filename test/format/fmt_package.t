`voxi fmt --check DIR` checks every source of the package of DIR, the same
sorted list that `voxi check DIR` reads, and `voxi fmt --write` rewrites files
in place. Nested packages, hidden entries and the package cache are never
formatted.

  $ mkdir -p shop/Geometry shop/tools shop/.hidden outside
  $ printf 'package Shop\n' > shop/voxi.pkg
  $ printf 'main : List Text -> ()\nmain _ = ()\n' > shop/main.voxi
  $ printf 'side : Int\nside = 1+2\n' > shop/Geometry/Area.voxi
  $ printf 'width : Int\nwidth = 1+2\n' > shop/Locked.voxi
  $ printf 'f x = x == 1 == 2\n' > shop/Broken.voxi
  $ printf 'package Tools\n' > shop/tools/voxi.pkg
  $ printf 'tool : Int\ntool = 1+2\n' > shop/tools/Tool.voxi
  $ printf 'hidden : Int\nhidden = 1+2\n' > shop/.hidden/Hidden.voxi
  $ printf 'outside : Int\noutside = 1+2\n' > outside/Outside.voxi
  $ ln -s ../outside/Outside.voxi shop/Linked.voxi
  $ export VOXI_CACHE=$PWD/shop/cache
  $ mkdir -p shop/cache/git && cp shop/tools/Tool.voxi shop/cache/git/
  $ chmod 755 shop/Geometry/Area.voxi
  $ chmod 444 shop/Locked.voxi

--check lists every file that is not formatted, reading through a symbolic
link, and reports a file that does not parse.

  $ voxi fmt --check shop
  shop/Broken.voxi:1:14: comparisons do not chain
  shop/Geometry/Area.voxi: not formatted, run voxi fmt --write
  shop/Linked.voxi: not formatted, run voxi fmt --write
  shop/Locked.voxi: not formatted, run voxi fmt --write
  [1]
  $ voxi fmt --check shop/Geometry > from-subdirectory 2>&1
  [1]
  $ voxi fmt --check shop 2>&1 | diff - from-subdirectory

--write replaces each changed file and keeps its mode. It refuses a file that
does not parse, a read-only file and a symbolic link, which a rename would turn
into a copy, and reports each of them. Files that do not change keep their
modification time.

  $ find shop outside -type f -exec touch -t 200001010000 {} +
  $ touch -t 200001010001 stamp
  $ voxi fmt --write shop
  shop/Broken.voxi:1:14: comparisons do not chain
  shop/Linked.voxi: skipped, symbolic link
  shop/Locked.voxi: skipped, Permission denied
  [1]
  $ find shop outside -type f -newer stamp
  shop/Geometry/Area.voxi
  $ cat shop/Geometry/Area.voxi
  side : Int
  side = 1 + 2
  $ ls -l shop/Geometry/Area.voxi | cut -c1-10
  -rwxr-xr-x
  $ ls -l shop/Locked.voxi | cut -c1-10
  -r--r--r--
  $ cat shop/Locked.voxi shop/Broken.voxi outside/Outside.voxi
  width : Int
  width = 1+2
  f x = x == 1 == 2
  outside : Int
  outside = 1+2
  $ ls -A shop shop/Geometry
  shop:
  .hidden
  Broken.voxi
  Geometry
  Linked.voxi
  Locked.voxi
  cache
  main.voxi
  tools
  voxi.pkg
  
  shop/Geometry:
  Area.voxi

A second pass changes nothing: the same files are skipped, and no content or
modification time moves.

  $ find shop outside -type f -exec cksum {} + | sort > before
  $ touch -t 200001010000 shop/Geometry/Area.voxi
  $ voxi fmt --write shop
  shop/Broken.voxi:1:14: comparisons do not chain
  shop/Linked.voxi: skipped, symbolic link
  shop/Locked.voxi: skipped, Permission denied
  [1]
  $ find shop outside -type f -newer stamp
  $ find shop outside -type f -exec cksum {} + | sort | diff before -

Once the skipped files are fixed, --write formats the rest and --check passes.

  $ chmod 644 shop/Locked.voxi
  $ printf 'f x = x == 1\n' > shop/Broken.voxi
  $ rm shop/Linked.voxi
  $ voxi fmt --write shop
  $ voxi fmt --check shop
  $ cat shop/Locked.voxi
  width : Int
  width = 1 + 2
  $ cat shop/tools/Tool.voxi shop/cache/git/Tool.voxi shop/.hidden/Hidden.voxi
  tool : Int
  tool = 1+2
  tool : Int
  tool = 1+2
  hidden : Int
  hidden = 1+2

--write and --check also take a single file, which needs no package.

  $ voxi fmt --check outside/Outside.voxi
  outside/Outside.voxi: not formatted, run voxi fmt --write
  [1]
  $ voxi fmt --write outside/Outside.voxi
  $ voxi fmt --check outside/Outside.voxi
  $ cat outside/Outside.voxi
  outside : Int
  outside = 1 + 2

A directory outside any package and a file that does not exist are errors.

  $ voxi fmt --check outside
  voxi: outside is not inside a package
  [1]
  $ voxi fmt --write missing.voxi
  voxi: missing.voxi: No such file or directory
  [1]
