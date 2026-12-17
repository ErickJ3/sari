Each benchmark prints the same checksum at its test size when built with
`voxi build`, run by the interpreter, and written in C.

  $ for dir in */; do
  >   name=${dir%/}
  >   size=$(cat $name/test-size)
  >   voxi build $name/$name.voxi -o $name.native
  >   cc -O2 -o $name.c.out $name/$name.c
  >   echo "$name $(./$name.native $size) $(voxi run $name/$name.voxi $size) $(./$name.c.out $size)"
  > done
  binarytrees 135854 135854 135854
  closures 608825 608825 608825
  dispatch 133949 133949 133949
  rbtree 100 100 100
  tailcalls 1706781 1706781 1706781
