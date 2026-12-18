A broken block names the column it expected and, with a note, the line where
the block starts. Each mistake is reported once.

A case one column deeper than the others opens a block that nothing asked for.

  $ printf 'f x =\n  when x is\n    0 -> 1\n     1 -> 2\n    _ -> 3\n' > deeper_case.voxi
  $ voxi parse deeper_case.voxi > /dev/null
  deeper_case.voxi:4:6: this line is indented deeper than the line before but nothing opens a block there; expected it at column 5, like the rest of the block
  deeper_case.voxi:3:5: note: the block starts here
  [1]

A case one column shallower falls between the cases and the line of the
`when`. It is read as a case, so the case after it parses.

  $ printf 'f x =\n  when x is\n    0 -> 1\n   1 -> 2\n    _ -> 3\n' > shallow_case.voxi
  $ voxi parse shallow_case.voxi
  (file (= (f x) (block (when x (-> 0 1) (-> 1 2) (-> _ 3)))))
  shallow_case.voxi:4:4: expected this line at column 5, like the rest of its block, or at column 3 to close the block
  shallow_case.voxi:3:5: note: the block starts here
  [1]

A line dedented too far, but not back to the enclosing block, stays in the
block of the local equations above it.

  $ printf 'f x =\n    a = 1\n    b = 2\n  a + b\n' > dedented.voxi
  $ voxi parse dedented.voxi > /dev/null
  dedented.voxi:4:3: expected this line at column 5, like the rest of its block, or at column 1 to close the block
  dedented.voxi:2:5: note: the block starts here
  [1]

A deeper line continues the line before only when it starts with an operator,
`then`, `else`, `and` or `or`. A deeper top-level line has no block to name.

  $ printf 'f x =\n  x\n    + 1\ng x =\n  x\n    1\n' > continued.voxi
  $ voxi parse continued.voxi > /dev/null
  continued.voxi:6:5: this line is indented deeper than the line before but nothing opens a block there; expected it at column 3, like the rest of the block
  continued.voxi:5:3: note: the block starts here
  [1]
  $ printf 'f x = 1\n  g = 2\n' > top.voxi
  $ voxi parse top.voxi > /dev/null
  top.voxi:2:3: this line is indented deeper than the line before but nothing opens a block there; expected it at column 1, like the rest of the file
  [1]

A line that needs a block below it says how deep the block must go. What goes
wrong on the next line is the same mistake and is not reported again.

  $ printf 'f x =\n  when x is\n  0 -> 1\n' > flat_case.voxi
  $ voxi parse flat_case.voxi > /dev/null
  flat_case.voxi:2:12: expected an indented block on the next line, deeper than column 3
  [1]

  $ printf 'f x =\n  y = when x is\n  y\n' > no_block.voxi
  $ voxi parse no_block.voxi > /dev/null
  no_block.voxi:2:16: expected an indented block on the next line, deeper than column 3
  [1]
  $ printf 'f x =\ng = 1\n' > no_body.voxi
  $ voxi parse no_body.voxi > /dev/null
  no_body.voxi:1:6: expected an expression on this line, or an indented block on the next line, deeper than column 1
  [1]

A run of tabs is one error. The line is still read, a tab reaching the next
multiple of 8 columns, so tab-indented cases stay in their block.

  $ printf 'f x =\n  when x is\n\t0 -> 1\n  \t_ -> 2\n' > tabs.voxi
  $ voxi parse tabs.voxi
  (file (= (f x) (block (when x (-> 0 1) (-> _ 2)))))
  tabs.voxi:3:1: tabs are not allowed, indent with spaces
  tabs.voxi:4:3: tabs are not allowed, indent with spaces
  [1]

A column in a layout message is the one layout reads, which can differ from
the byte column of FILE:LINE:COLUMN on a line indented with tabs. The message
says so.

  $ printf 'f x =\n\twhen x is\n\ty\n' > tab_block.voxi
  $ voxi parse tab_block.voxi > /dev/null
  tab_block.voxi:2:1: tabs are not allowed, indent with spaces
  tab_block.voxi:2:11: expected an indented block on the next line, deeper than column 9, counting a tab to the next multiple of 8 columns
  tab_block.voxi:3:1: tabs are not allowed, indent with spaces
  [1]
  $ printf 'f x =\n\ta = 1\n  a\n' > tab_misaligned.voxi
  $ voxi parse tab_misaligned.voxi > /dev/null
  tab_misaligned.voxi:2:1: tabs are not allowed, indent with spaces
  tab_misaligned.voxi:3:3: expected this line at column 9, like the rest of its block, or at column 1 to close the block, counting a tab to the next multiple of 8 columns
  tab_misaligned.voxi:2:2: note: the block starts here
  [1]
