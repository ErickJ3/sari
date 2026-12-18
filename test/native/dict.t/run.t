A hundred thousand ascending or descending inserts keep the dictionary
balanced, with every key found. Only the native build runs at this size; the
conformance suite runs a smaller one in both backends.

  $ sari build --debug big.sari -o big
  $ ./big
  ascending: size 100000, found 100000, height 22, balanced True
  descending: size 100000, found 100000, height 22, balanced True
  same pairs True
