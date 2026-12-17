`voxi check` type-checks every module after resolving its names. A program
that uses records, sum types, tuples, lists, classes with defaults and a
higher-kinded parameter, capabilities, handlers, `try`, local equations and
tests passes with no output.

  $ voxi check ok.voxi

A copy of links.voxi whose `line` prints, while its signature does not name
`Console`, is rejected at the call.

  $ voxi check links.voxi
  links.voxi:26:3: Console.print needs capability Console, which is not in scope
  [1]

One error does not hide the others, and a wrong operand is reported once.

  $ voxi check several.voxi
  several.voxi:6:15: expected Int, found List Int
  several.voxi:9:34: expected Text, found Int
  several.voxi:12:26: expected Status, found Int
  several.voxi:17:19: expected Text, found Int
  several.voxi:21:11: expected Bool, found Int
  [1]

`when`, equations by cases, lambdas and pattern bindings must cover every
case; a case that cannot match is an error.

  $ voxi check coverage.voxi
  coverage.voxi:7:3: when does not cover Dead _
  coverage.voxi:14:5: unreachable case
  coverage.voxi:17:1: equations of both do not cover True True
  coverage.voxi:21:1: equations of sizes do not cover [_, _]
  coverage.voxi:26:3: binding does not cover Nothing; use when or try
  coverage.voxi:35:9: lambda does not cover Dead _
  [1]

A capability is in scope through the enclosing signature or a `with`.
Referencing a function value needs its capabilities where the reference is
written. A handler implements every operation, with the right types, and its
equations see the capabilities around it, not itself.

  $ voxi check capabilities.voxi
  capabilities.voxi:8:13: Log.write needs capability Log, which is not in scope
  capabilities.voxi:14:15: logged needs capability Log, which is not in scope
  capabilities.voxi:17:21: logged needs capability Log, which is not in scope
  capabilities.voxi:24:3: handler for Log does not define flush
  capabilities.voxi:30:15: expected (), found Int
  capabilities.voxi:40:8: with needs a handler, found Int
  capabilities.voxi:41:3: logged needs capability Log, which is not in scope
  capabilities.voxi:49:18: Console.print needs capability Console, which is not in scope
  [1]

Classes are resolved by type: instances, defaults, constraints in the
context, structural `Eq`, and the shape of instance heads.

  $ voxi check classes.voxi
  classes.voxi:20:10: duplicate instance Pretty Color
  classes.voxi:23:10: instance Pretty Int has no method pretty
  classes.voxi:28:14: Map needs a type that takes 1 more type argument, found Color
  classes.voxi:32:16: a has no Pretty instance
  classes.voxi:34:10: instance Eq is not allowed: every type without functions or handlers has Eq
  classes.voxi:37:10: instance Show Int must be declared in the module of Show or of Int
  classes.voxi:40:17: an instance is for a named type applied to distinct type variables
  classes.voxi:44:15: a has no Ord instance; add Ord a to the context
  classes.voxi:47:17: a has no Show instance; add Show a to the context
  classes.voxi:50:19: Color has no Show instance
  classes.voxi:53:24: Event has no Eq: field done is a function
  classes.voxi:56:17: Int -> Int has no Eq: it is a function
  classes.voxi:59:49: List a has no Show instance
  classes.voxi:62:20: Text has no Num instance
  classes.voxi:64:29: type variable b does not occur in the type
  classes.voxi:67:12: class Pretty applies to one type variable
  [1]

A field is looked up in the record type of its target, once that type is
known.

  $ voxi check records.voxi
  records.voxi:12:30: expected Int, found Text
  records.voxi:15:23: Point has no field height
  records.voxi:18:18: Int has no field x
  records.voxi:21:46: cannot tell which record has field x
  records.voxi:29:17: expected Int, found Text
  records.voxi:35:7: Point takes 2 arguments, found 1
  [1]

`try` needs a `Result` with the same error type or a `Maybe`, returned by the
innermost function.

  $ voxi check try.voxi
  try.voxi:15:7: try on Result Int Text needs the function to return Result a Text, found Result Int Int
  try.voxi:20:7: try on Maybe Int needs the function to return Maybe a, found Result Int Text
  try.voxi:24:21: try needs a Result or a Maybe, found Int
  try.voxi:32:7: try outside a function
  [1]

Local bindings and local equations have one type, and a discarded value must
be `()`.

  $ voxi check locals.voxi
  locals.voxi:4:13: expected Int, found Text
  locals.voxi:22:3: expected (), found Int
  locals.voxi:26:1: parameters has 2 parameters, but its type Int -> Int takes 1
  locals.voxi:30:1: equations of cases have different numbers of parameters
  [1]

`main` takes the command-line arguments and may only require standard
capabilities.

  $ voxi check main.voxi
  main.voxi:6:1: main must have type List Text -> ()
  main.voxi:6:17: main may only require standard capabilities, not Audit
  main.voxi:6:24: main may only require standard capabilities, not Ord
  [1]

A test body is a `Bool`.

  $ voxi check tests.voxi
  tests.voxi:2:3: expected Bool, found Int
  [1]
