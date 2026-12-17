`voxi check` loads a file and every module it uses, resolves every name, and
prints nothing when all of them resolve. Here a capability, a type and an
alias come from modules in subdirectories, next to the standard modules.

  $ voxi check ok/main.voxi

Unknown names, across modules: a module with no file, a member a module does
not declare, a field no record declares, a type variable a type does not
bind.

  $ voxi check unknown/main.voxi
  unknown/main.voxi:1:10: unknown module Nowhere
  unknown/main.voxi:3:20: unknown type Lib.Missing
  unknown/main.voxi:6:35: unknown name Lib.nothing
  unknown/main.voxi:6:49: unknown field size
  unknown/main.voxi:7:5: unknown constructor Lib.Other
  unknown/main.voxi:7:18: unknown name undefined
  unknown/Lib.voxi:3:22: unknown type variable b
  unknown/Lib.voxi:6:16: unknown name count
  unknown/Lib.voxi:8:13: unknown type Box
  unknown/Lib.voxi:9:10: unknown constructor Box
  [1]

Duplicates: two imports with one name, a second group of equations, a name
bound twice in a pattern or a block, a constructor, a type parameter, a field,
a top-level value named like an operation of the module's own capability, and
a class named like a type.

  $ voxi check duplicate/main.voxi
  duplicate/main.voxi:1:24: duplicate declaration of Lib
  duplicate/main.voxi:9:1: duplicate declaration of f
  duplicate/main.voxi:15:10: duplicate declaration of a
  duplicate/main.voxi:17:3: duplicate declaration of b
  duplicate/Lib.voxi:1:28: duplicate declaration of Red
  duplicate/Lib.voxi:3:12: duplicate declaration of a
  duplicate/Lib.voxi:5:3: duplicate declaration of width
  duplicate/Lib.voxi:10:1: duplicate declaration of get
  duplicate/Lib.voxi:13:7: duplicate declaration of Color
  [1]

Unused imports and local names. A name that starts with `_` may go unused, and
a local equation that only calls itself is unused.

  $ voxi check unused/main.voxi
  unused/main.voxi:1:5: unused import Lib
  unused/main.voxi:5:3: unused name extra
  unused/main.voxi:7:3: unused name loop
  unused/main.voxi:8:21: unused name item
  unused/Lib.voxi:4:10: unused name n
  [1]

An import cycle is reported at the `use` that closes it, even through the file
being checked.

  $ voxi check cycle/Main.voxi
  cycle/B.voxi:1:5: import cycle: Main -> A -> B -> Main
  [1]

A top-level signature needs equations and equations need a signature. Only a
standard module may declare a type without a definition, and a user file may
not take the name of a standard module.

  $ voxi check signatures/main.voxi
  signatures/main.voxi:1:5: List is a standard module
  signatures/main.voxi:1:5: unused import List
  signatures/main.voxi:3:6: type Handle has no definition
  signatures/main.voxi:5:1: equations of helper have no signature
  signatures/main.voxi:7:1: signature of waiting has no equations
  signatures/Lib.voxi:1:1: signature of ready has no equations
  signatures/Lib.voxi:3:1: equations of later have no signature
  [1]

Names of the wrong kind, and a name that reads both as a module and as a
declaration of another module.

  $ voxi check kinds/main.voxi
  kinds/main.voxi:6:10: Show is a class, not a type
  kinds/main.voxi:9:9: Int is a type, not a capability or class
  kinds/main.voxi:9:16: ambiguous name Http.Client
  kinds/main.voxi:12:10: Int is not a class
  kinds/main.voxi:16:3: Show has no method display
  kinds/main.voxi:20:3: Show is not a capability
  kinds/main.voxi:26:5: Http.Session has no operation post
  [1]
