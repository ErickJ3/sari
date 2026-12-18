`sari --rich-errors` shows each error with its source line and a caret
underline. An emoji takes two columns, so the carets stay under `nope`.

  $ cat > emoji.sari <<'SARI'
  > label : Text -> Text
  > label name = "😀 {nope}" ++ name
  > SARI
  $ sari --rich-errors check emoji.sari
  emoji.sari:2:21: unknown name nope
    |
  2 | label name = "😀 {nope}" ++ name
    |                   ^^^^
  [1]

A tab shows as spaces up to the next multiple of four columns, in the line and
under it.

  $ printf 'label : Text -> Text\nlabel n =\n\t"é" ++ missing\n' > tab.sari
  $ sari --rich-errors check tab.sari
  tab.sari:2:7: unused name n
    |
  2 | label n =
    |       ^
  tab.sari:3:1: tabs are not allowed, indent with spaces
    |
  3 |     "é" ++ missing
    | ^^^^
  tab.sari:3:10: unknown name missing
    |
  3 |     "é" ++ missing
    |            ^^^^^^^
  [1]

A broken block shows the misplaced line, then the line where its block starts.

  $ printf 'f x =\n  when x is\n    0 -> 1\n   _ -> 2\n' > case.sari
  $ sari --rich-errors parse case.sari > /dev/null
  case.sari:4:4: expected this line at column 5, like the rest of its block, or at column 3 to close the block
    |
  4 |    _ -> 2
    |    ^
  case.sari:3:5: note: the block starts here
    |
  3 |     0 -> 1
    |     ^
  [1]

A span across lines is underlined to the end of its first line. The gutter
widens with the line number.

  $ printf '\n\n\n\n\n\n\n\n\nvalue : Int\nvalue = "a"\n  ++ "b"\n' > long.sari
  $ sari --rich-errors check long.sari
  long.sari:11:9: expected Int, found Text
     |
  11 | value = "a"
     |         ^^^ continues to line 12
  [1]

Standard error is not a terminal here, so errors keep the one-line form, as
they do with `--short-errors`.

  $ sari check emoji.sari
  emoji.sari:2:21: unknown name nope
  [1]
  $ sari --short-errors check emoji.sari
  emoji.sari:2:21: unknown name nope
  [1]

A note shows the line it points to, also in another module.

  $ mkdir units && printf 'seconds : Int -> Int\nseconds count = count * 1000\n' > units/Units.sari
  $ printf 'use Units\n\ntimeout : Int\ntimeout = Units.seconds "5"\n' > units/main.sari
  $ sari --rich-errors check units/main.sari
  units/main.sari:4:25: expected Int, found Text
    |
  4 | timeout = Units.seconds "5"
    |                         ^^^
  units/Units.sari:1:11: note: seconds declares this parameter type
    |
  1 | seconds : Int -> Int
    |           ^^^
  [1]
