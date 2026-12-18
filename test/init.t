`sari init NAME` creates package NAME in a new directory NAME: a manifest and
a main module with an entry point and a test.

  $ sari init Shop
  $ ls Shop
  main.sari
  sari.pkg
  $ cat Shop/sari.pkg
  package Shop
  $ cd Shop
  $ sari check main.sari
  $ sari run main.sari
  Hello from Shop!
  $ sari test main.sari
  ok greeting names the package
  1 passed, 0 failed
  $ sari fmt --check main.sari
  $ sari build main.sari
  $ ./main
  Hello from Shop!
  $ cd ..

It never overwrites: an existing directory or file named NAME stops it before
it writes anything.

  $ sari init Shop
  sari: Shop already exists
  [1]
  $ ls Shop
  main
  main.sari
  sari.pkg
  $ touch Cart
  $ sari init Cart
  sari: Cart already exists
  [1]
  $ ln -s nowhere Dangling
  $ sari init Dangling
  sari: Dangling already exists
  [1]
  $ ls -l Cart | cut -c1
  -

NAME must be a package name the manifest accepts.

  $ sari init shop
  sari: "shop" is not a package name: it starts with an upper-case letter and holds only letters, digits and _
  [1]
  $ sari init .
  sari: "." is not a package name: it starts with an upper-case letter and holds only letters, digits and _
  [1]
  $ sari init Shop/Cart
  sari: "Shop/Cart" is not a package name: it starts with an upper-case letter and holds only letters, digits and _
  [1]
  $ sari init Text
  sari: Text is a standard module
  [1]
  $ ls
  Cart
  Dangling
  Shop
