`sari check` loads a file and every module it uses, resolves every name, and
prints nothing when all of them resolve. Here a capability, a type and an
alias come from modules in subdirectories, next to the standard modules.

  $ sari check ok/main.sari

Unknown names, across modules: a module with no file, a member a module does
not declare, a field no record declares, a type variable a type does not
bind.

  $ sari check unknown/main.sari
  unknown/main.sari:1:10: unknown module Nowhere
  unknown/main.sari:3:20: unknown type Lib.Missing
  unknown/main.sari:6:35: unknown name Lib.nothing
  unknown/main.sari:6:49: unknown field size
  unknown/main.sari:7:5: unknown constructor Lib.Other
  unknown/main.sari:7:18: unknown name undefined
  unknown/Lib.sari:5:12: unknown type variable b
  unknown/Lib.sari:8:16: unknown name count
  unknown/Lib.sari:10:13: unknown type Box
  unknown/Lib.sari:11:10: unknown constructor Box
  [1]

Duplicates: two imports with one name, an import named like a local type, a
second group of equations, a name bound twice in a pattern or a block, a
constructor, a type parameter, a field, a top-level value named like an
operation of the module's own capability, and a class named like a type.

  $ sari check duplicate/main.sari
  duplicate/main.sari:1:24: duplicate declaration of Lib
  duplicate/main.sari:1:5: note: first declared here
  duplicate/main.sari:1:29: duplicate declaration of Console
  duplicate/main.sari:3:6: note: first declared here
  duplicate/main.sari:12:1: duplicate declaration of f
  duplicate/main.sari:6:1: note: first declared here
  duplicate/main.sari:18:10: duplicate declaration of a
  duplicate/main.sari:18:7: note: first declared here
  duplicate/main.sari:20:3: duplicate declaration of b
  duplicate/main.sari:19:3: note: first declared here
  duplicate/Lib.sari:1:28: duplicate declaration of Red
  duplicate/Lib.sari:1:14: note: first declared here
  duplicate/Lib.sari:3:12: duplicate declaration of a
  duplicate/Lib.sari:3:10: note: first declared here
  duplicate/Lib.sari:5:3: duplicate declaration of width
  duplicate/Lib.sari:4:3: note: first declared here
  duplicate/Lib.sari:10:1: duplicate declaration of get
  duplicate/Lib.sari:8:3: note: the capability declares it here
  duplicate/Lib.sari:13:7: duplicate declaration of Color
  duplicate/Lib.sari:1:6: note: first declared here
  [1]

Unused imports and local names. A name that starts with `_` may go unused, and
a local equation that only calls itself is unused.

  $ sari check unused/main.sari
  unused/main.sari:1:5: unused import Lib
  unused/main.sari:5:3: unused name extra
  unused/main.sari:7:3: unused name loop
  unused/main.sari:8:21: unused name item
  unused/Lib.sari:4:10: unused name n
  [1]

An import cycle is reported at the `use` that closes it, even through the file
being checked.

  $ sari check cycle/Main.sari
  cycle/B.sari:1:5: import cycle: Main -> A -> B -> Main
  [1]

A top-level signature needs equations and equations need a signature. Only a
standard module may declare a type without a definition, and a user file may
not take the name of a standard module.

  $ sari check signatures/main.sari
  signatures/main.sari:1:5: List is a standard module
  signatures/main.sari:1:5: unused import List
  signatures/main.sari:3:6: type Handle has no definition
  signatures/main.sari:5:1: equations of helper have no signature
  signatures/main.sari:7:1: signature of waiting has no equations
  signatures/Lib.sari:1:1: signature of ready has no equations
  signatures/Lib.sari:3:1: equations of later have no signature
  [1]

Names of the wrong kind, a class default that is not one of its methods, and a
type that reads both as a module and as a declaration of another module.

  $ sari check kinds/main.sari
  kinds/main.sari:5:3: Show has no method other
  kinds/main.sari:5:13: unknown name missing
  kinds/main.sari:7:10: Show is a class, not a type
  kinds/main.sari:10:9: Int is a type, not a capability or class
  kinds/main.sari:10:16: ambiguous name Http.Client
  kinds/main.sari:13:10: Int is not a class
  kinds/main.sari:17:3: Show has no method display
  kinds/main.sari:21:3: Show is not a capability
  kinds/main.sari:26:3: handler for Session does not define get
  kinds/main.sari:27:5: Http.Session has no operation post
  [1]

In an expression the longest imported prefix is the module, so
`Http.Client.get` is `get` of module `Http.Client` even though module `Http`
has a capability `Client`. After the module, one more name is a capability of
it, and a bare capability is one of the current module.

  $ sari check chains/main.sari
  chains/main.sari:13:3: unknown name Log.read
  chains/main.sari:14:3: unknown name Http.Session.post
  [1]

A module name matches file and directory names with the same case only, so
`Main` does not reach the file being checked, main.sari, and `Shop.Money`
does not reach shop/money.sari.

  $ sari check case/main.sari
  case/main.sari:1:8: unknown module Shop.Money
  case/A.sari:1:5: unknown module Main
  [1]

The file given to the compiler may not take the name of a standard module
either: its `Just` would share the name `Prelude.Just` with the one of
`Maybe`.

  $ sari check entry/Prelude.sari
  entry/Prelude.sari:1:1: Prelude is a standard module
  [1]

Only a regular file is a module, not a directory named Foo.sari, and such a
directory does not hide a standard module either.

  $ sari check directory/main.sari
  directory/main.sari:1:5: unknown module Foo
  [1]

A standard module needs no `use`: a qualified value, constructor or pattern
(`Net.get`, `Clock.Duration`, `Net.Timeout`, `Text.Parse.int`), a qualified
type (`Net.Response`), a capability named like its module in a context or a
handler head (`Net`, `Timer`), a type named like its module (`Dict`) and a
handler value in a `with` (`Net.offline`) all resolve. `report.status` starts
with a lowercase name, so it reads a field and names no module.

  $ sari check implicit/main.sari

A type, capability or class the module declares comes before a standard
module of the same name: here `Clock.now` is the local operation, which
returns an `Int`, and `Dict` the local type.

  $ sari check shadow/main.sari

Once the module declares `Clock`, no name that starts with `Clock` reaches
the standard module, not even one the local `Clock` lacks: `Clock.now` stays
the local operation and `Clock.Duration` and `Clock.fixed` are errors.

  $ sari check shadow/mixed.sari
  shadow/mixed.sari:7:8: the local Clock has no Duration
  shadow/mixed.sari:1:12: note: Clock is declared here; an alias such as `use Clock as StdClock` reaches the standard module Clock
  shadow/mixed.sari:11:9: the local Clock has no fixed
  shadow/mixed.sari:1:12: note: Clock is declared here; an alias such as `use Clock as StdClock` reaches the standard module Clock
  [1]

An alias reaches the standard module next to the local declaration.

  $ sari check shadow/alias.sari

A standard module name cannot serve as an alias for another module, even
one of its own submodules. The error points to the alias alone, whether
the program uses it or leaves it unused.

  $ sari check alias/Mix.sari
  alias/Mix.sari:1:12: Text is a standard module
  [1]
  $ printf 'use Text.Parse as Text\n\nn : Int\nn = 1\n' > alias/sub.sari
  $ sari check alias/sub.sari
  alias/sub.sari:1:19: Text is a standard module
  [1]
  $ sari run alias/ok.sari
  True

A rejected alias leaves standard names visible. A name missing from the
standard module can still resolve through the alias during recovery.

  $ printf 'use Lib as Text\n\nn : Int\nn = Text.length ""\n' > alias/standard.sari
  $ sari check alias/standard.sari
  alias/standard.sari:1:12: Text is a standard module
  [1]
  $ printf 'use Lib as Text\n\nn : Int\nn = Text.f 6\n' > alias/fallback.sari
  $ sari check alias/fallback.sari
  alias/fallback.sari:1:12: Text is a standard module
  [1]

Even when both modules define `length`, `Text.length` takes a text and
bare `Text` still names the Prelude type.

  $ printf 'type Other\n  = Kit\n\nlength : Int -> Int\nlength x = x\n' > alias/Other.sari
  $ printf 'use Other as Text\n\ns : Text\ns = ""\n\nn : Int\nn = Text.length s\n' > alias/both.sari
  $ sari check alias/both.sari
  alias/both.sari:1:14: Text is a standard module
  [1]

A rejected alias does not count as a duplicate of a local declaration or
another import, in either order. An identity alias counts as a normal import.

  $ printf 'use Lib as Clock\n\ncapability Clock\n  now : () -> Int\n' > alias/local.sari
  $ sari check alias/local.sari
  alias/local.sari:1:12: Clock is a standard module
  [1]
  $ printf 'use Lib as Text, Text, Lib as Text\n\nn : Int\nn = Text.length ""\n' > alias/conflict.sari
  $ sari check alias/conflict.sari
  alias/conflict.sari:1:12: Text is a standard module
  alias/conflict.sari:1:31: Text is a standard module
  [1]
  $ printf 'use Text as Text, Text\n\nn : Int\nn = 1\n' > alias/identity.sari
  $ sari check alias/identity.sari
  alias/identity.sari:1:13: unused import Text
  alias/identity.sari:1:19: duplicate declaration of Text
  alias/identity.sari:1:13: note: first declared here
  [1]

A `use` without an alias that takes the name of a local declaration is a
duplicate, and its module stays out of reach.

  $ sari check shadow/explicit.sari
  shadow/explicit.sari:1:5: duplicate declaration of Clock
  shadow/explicit.sari:3:12: note: first declared here
  shadow/explicit.sari:9:8: unknown type Clock.Duration
  [1]

A file named like a standard module is an error when a program names that
module, with or without a `use`, and goes unnoticed while no program names it.

  $ sari check clash/main.sari
  clash/main.sari:1:9: Net is a standard module
  [1]

  $ sari check clash/prelude.sari
