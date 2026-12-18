`voxi init NAME` creates package NAME in a new directory NAME: a manifest and
a main module with an entry point and a test.

  $ voxi init Shop
  $ ls Shop
  main.voxi
  voxi.pkg
  $ cat Shop/voxi.pkg
  package Shop
  $ cd Shop
  $ voxi check main.voxi
  $ voxi run main.voxi
  Hello from Shop!
  $ voxi test main.voxi
  ok greeting names the package
  1 passed, 0 failed
  $ voxi fmt --check main.voxi
  $ voxi build main.voxi
  $ ./main
  Hello from Shop!
  $ cd ..

It never overwrites: an existing directory or file named NAME stops it before
it writes anything.

  $ voxi init Shop
  voxi: Shop already exists
  [1]
  $ ls Shop
  main
  main.voxi
  voxi.pkg
  $ touch Cart
  $ voxi init Cart
  voxi: Cart already exists
  [1]
  $ ln -s nowhere Dangling
  $ voxi init Dangling
  voxi: Dangling already exists
  [1]
  $ ls -l Cart | cut -c1
  -

NAME must be a package name the manifest accepts.

  $ voxi init shop
  voxi: "shop" is not a package name: it starts with an upper-case letter and holds only letters, digits and _
  [1]
  $ voxi init .
  voxi: "." is not a package name: it starts with an upper-case letter and holds only letters, digits and _
  [1]
  $ voxi init Shop/Cart
  voxi: "Shop/Cart" is not a package name: it starts with an upper-case letter and holds only letters, digits and _
  [1]
  $ voxi init Text
  voxi: Text is a standard module
  [1]
  $ ls
  Cart
  Dangling
  Shop
