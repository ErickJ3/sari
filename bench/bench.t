Each benchmark prints the same checksum at its test size when built with
`sari build`, run by the interpreter, and written in C.

  $ for dir in */test-size; do
  >   name=${dir%/test-size}
  >   size=$(cat $name/test-size)
  >   sari build $name/$name.sari -o $name.native
  >   cc -O2 -o $name.c.out $name/$name.c
  >   echo "$name $(./$name.native $size) $(sari run $name/$name.sari $size) $(./$name.c.out $size)"
  > done
  binarytrees 135854 135854 135854
  cfold 45759 45759 45759
  closures 608825 608825 608825
  deriv 2202 2202 2202
  dispatch 133949 133949 133949
  dispatchmod 133949 133949 133949
  fib 610 610 610
  floatmath 42007 42007 42007
  intmath -7769546071228943365 -7769546071228943365 -7769546071228943365
  nqueens 92 92 92
  rbtree 100 100 100
  sqrtsum 7942 7942 7942
  tailcalls 1706781 1706781 1706781
  textbuild 171341900 171341900 171341900

Moving visit and its instances into Shape keeps the full-size result.

  $ ./dispatch.native "$(cat dispatch/size)" > expected
  $ ./dispatchmod.native "$(cat dispatchmod/size)" > actual
  $ diff expected actual
