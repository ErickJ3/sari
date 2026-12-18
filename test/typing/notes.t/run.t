An error says where its requirement comes from with notes after it, each
naming a place in the program: the parameter or result type of a signature,
the first declaration of a name, the context of the enclosing function or the
value a `when` matches.

A copy of links.voxi broken in five ways. `check` calls `Net.get` without
`Net` in its context; `try` cannot pass on a `Net.Problem` from a function
whose errors are `Text`; `line` returns an `Int` against its result type and
is declared twice; and `Console.print` gets an `Int`, which its signature in
the standard Console module rules out.

  $ voxi check links.voxi
  links.voxi:17:10: Net.get needs capability Net, which is not in scope
  links.voxi:13:9: note: check does not list Net in its context
  links.voxi:24:14: try cannot pass on error type Problem: the function returns Result Int Text
  links.voxi:22:30: note: status_code declares this result type
  links.voxi:30:21: expected Text, found Int
  links.voxi:27:18: note: line declares this result type
  links.voxi:37:1: duplicate declaration of line
  links.voxi:27:1: note: first declared here
  links.voxi:48:17: expected Text, found Int
  <std>/Console.voxi:4:11: note: Console.print declares this parameter type
  [1]

A `when` on a list that misses the longer lists points to the list matched.

  $ voxi check lists.voxi
  lists.voxi:3:3: when does not cover [_, _]
  lists.voxi:3:8: note: this value has type List Int
  [1]

An argument that does not fit a function of another module points to the
parameter in that module.

  $ voxi check units/main.voxi
  units/main.voxi:4:25: expected Int, found Text
  units/Units.voxi:1:11: note: seconds declares this parameter type
  [1]
