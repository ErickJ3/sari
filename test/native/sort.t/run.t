`List.sort_by` and `List.traverse` run on a million elements in constant
stack, natively. The interpreter gives the same results, too slowly for the
test suite.

  $ voxi build --debug big.voxi -o big
  $ ./big
  1000000 True
  1000000 True
  1000000 10 20 30
  negative -1
