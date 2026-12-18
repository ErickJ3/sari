voxi test DIR runs the tests of every source of the package of DIR, in the
order of their paths and then of their declarations. Each file runs its own
tests once, even when several sources use it.

  $ mkdir -p shop/Util
  $ printf 'package Shop\n' > shop/voxi.pkg
  $ cat > shop/Util/Money.voxi <<'VOXI'
  > double : Int -> Int
  > double n = n * 2
  > 
  > test "double of two" = double 2 == 5
  > 
  > test "double of three" = double 3 == 6
  > VOXI
  $ cat > shop/Cart.voxi <<'VOXI'
  > use Util.Money
  > 
  > total : Int
  > total = Util.Money.double 10
  > 
  > test "cart total" = total == 20
  > VOXI
  $ cat > shop/main.voxi <<'VOXI'
  > use Util.Money
  > 
  > main : List Text -> ()
  > main _ = ()
  > 
  > test "main doubles" = Util.Money.double 1 == 2
  > VOXI
  $ voxi test shop
  ok cart total
  FAIL shop/Util/Money.voxi:4 double of two
    left:  4
    right: 5
  ok double of three
  ok main doubles
  3 passed, 1 failed
  [1]

The package of a subdirectory is the same package, and its paths are spelled
from where voxi runs.

  $ (cd shop/Util && voxi test .)
  ok cart total
  FAIL ../Util/Money.voxi:4 double of two
    left:  4
    right: 5
  ok double of three
  ok main doubles
  3 passed, 1 failed
  [1]

--filter TEXT runs only the tests whose name contains TEXT, case-sensitively,
so the failing test can be rerun alone. The total counts the selected tests.

  $ voxi test --filter 'of two' shop
  FAIL shop/Util/Money.voxi:4 double of two
    left:  4
    right: 5
  0 passed, 1 failed
  [1]
  $ voxi test --filter Double shop
  voxi: no test name contains "Double"
  [1]

--list prints the selected tests without running them.

  $ voxi test --list shop
  shop/Cart.voxi:6 cart total
  shop/Util/Money.voxi:4 double of two
  shop/Util/Money.voxi:6 double of three
  shop/main.voxi:6 main doubles
  $ voxi test --list --filter double shop/Util/Money.voxi
  shop/Util/Money.voxi:4 double of two
  shop/Util/Money.voxi:6 double of three
  $ voxi test --filter nothing --list shop
  voxi: no test name contains "nothing"
  [1]

Without --filter, a package with no tests passes.

  $ mkdir empty && printf 'package Empty\n' > empty/voxi.pkg
  $ printf 'answer : Int\nanswer = 42\n' > empty/Answer.voxi
  $ voxi test empty
  0 passed, 0 failed

Errors in any source are reported as voxi check DIR reports them, and no test
runs.

  $ printf 'broken : Int\nbroken = "no"\n' > shop/Broken.voxi
  $ voxi test shop
  shop/Broken.voxi:2:10: expected Int, found Text
  shop/Broken.voxi:1:10: note: broken declares this result type
  [1]
  $ mkdir outside && voxi test outside
  voxi: outside is not inside a package
  [1]
