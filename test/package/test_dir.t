sari test DIR runs the tests of every source of the package of DIR, in the
order of their paths and then of their declarations. Each file runs its own
tests once, even when several sources use it.

  $ mkdir -p shop/Util
  $ printf 'package Shop\n' > shop/sari.pkg
  $ cat > shop/Util/Money.sari <<'SARI'
  > double : Int -> Int
  > double n = n * 2
  > 
  > test "double of two" = double 2 == 5
  > 
  > test "double of three" = double 3 == 6
  > SARI
  $ cat > shop/Cart.sari <<'SARI'
  > use Util.Money
  > 
  > total : Int
  > total = Util.Money.double 10
  > 
  > test "cart total" = total == 20
  > SARI
  $ cat > shop/main.sari <<'SARI'
  > use Util.Money
  > 
  > main : List Text -> ()
  > main _ = ()
  > 
  > test "main doubles" = Util.Money.double 1 == 2
  > SARI
  $ sari test shop
  ok cart total
  FAIL shop/Util/Money.sari:4 double of two
    left:  4
    right: 5
  ok double of three
  ok main doubles
  3 passed, 1 failed
  [1]

The package of a subdirectory is the same package, and its paths are spelled
from where sari runs.

  $ (cd shop/Util && sari test .)
  ok cart total
  FAIL ../Util/Money.sari:4 double of two
    left:  4
    right: 5
  ok double of three
  ok main doubles
  3 passed, 1 failed
  [1]

--filter TEXT runs only the tests whose name contains TEXT, case-sensitively,
so the failing test can be rerun alone. The total counts the selected tests.

  $ sari test --filter 'of two' shop
  FAIL shop/Util/Money.sari:4 double of two
    left:  4
    right: 5
  0 passed, 1 failed
  [1]
  $ sari test --filter Double shop
  sari: no test name contains "Double"
  [1]

--list prints the selected tests without running them.

  $ sari test --list shop
  shop/Cart.sari:6 cart total
  shop/Util/Money.sari:4 double of two
  shop/Util/Money.sari:6 double of three
  shop/main.sari:6 main doubles
  $ sari test --list --filter double shop/Util/Money.sari
  shop/Util/Money.sari:4 double of two
  shop/Util/Money.sari:6 double of three
  $ sari test --filter nothing --list shop
  sari: no test name contains "nothing"
  [1]

Without --filter, a package with no tests passes.

  $ mkdir empty && printf 'package Empty\n' > empty/sari.pkg
  $ printf 'answer : Int\nanswer = 42\n' > empty/Answer.sari
  $ sari test empty
  0 passed, 0 failed

Errors in any source are reported as sari check DIR reports them, and no test
runs.

  $ printf 'broken : Int\nbroken = "no"\n' > shop/Broken.sari
  $ sari test shop
  shop/Broken.sari:2:10: expected Int, found Text
  shop/Broken.sari:1:10: note: broken declares this result type
  [1]
  $ mkdir outside && sari test outside
  sari: outside is not inside a package
  [1]
