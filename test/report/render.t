`voxi --rich-errors` shows each error with its source line and a caret
underline. An emoji takes two columns, so the carets stay under `nope`.

  $ cat > emoji.voxi <<'VOXI'
  > label : Text -> Text
  > label name = "😀 {nope}" ++ name
  > VOXI
  $ voxi --rich-errors check emoji.voxi
  emoji.voxi:2:21: unknown name nope
    |
  2 | label name = "😀 {nope}" ++ name
    |                   ^^^^
  [1]

A tab shows as spaces up to the next multiple of four columns, in the line and
under it.

  $ printf 'label : Text -> Text\nlabel n =\n\t"é" ++ missing\n' > tab.voxi
  $ voxi --rich-errors check tab.voxi
  tab.voxi:2:7: unused name n
    |
  2 | label n =
    |       ^
  tab.voxi:3:1: tabs are not allowed, indent with spaces
    |
  3 |     "é" ++ missing
    | ^^^^
  tab.voxi:3:10: unknown name missing
    |
  3 |     "é" ++ missing
    |            ^^^^^^^
  [1]

A span across lines is underlined to the end of its first line. The gutter
widens with the line number.

  $ printf '\n\n\n\n\n\n\n\n\nvalue : Int\nvalue = "a"\n  ++ "b"\n' > long.voxi
  $ voxi --rich-errors check long.voxi
  long.voxi:11:9: expected Int, found Text
     |
  11 | value = "a"
     |         ^^^ continues to line 12
  [1]

Standard error is not a terminal here, so errors keep the one-line form, as
they do with `--short-errors`.

  $ voxi check emoji.voxi
  emoji.voxi:2:21: unknown name nope
  [1]
  $ voxi --short-errors check emoji.voxi
  emoji.voxi:2:21: unknown name nope
  [1]
