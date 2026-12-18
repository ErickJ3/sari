`voxi check` type-checks every module after resolving its names. A program
that uses records, sum types, tuples, lists, classes with defaults and a
higher-kinded parameter, capabilities, handlers, `try`, local equations and
tests passes with no output.

  $ voxi check ok.voxi

A copy of links.voxi whose `line` prints, while its signature does not name
`Console`, is rejected at the call.

  $ voxi check links.voxi
  links.voxi:24:3: Console.print needs capability Console, which is not in scope
  links.voxi:22:1: note: line does not list Console in its context
  [1]

Naming `Net` without a `use` grants no capability: `Net.get` in a function
whose signature does not list `Net` is the same error.

  $ voxi check net_context.voxi
  net_context.voxi:3:8: Net.get needs capability Net, which is not in scope
  net_context.voxi:1:1: note: fetch does not list Net in its context
  [1]

One error does not hide the others, and a wrong operand is reported once.

  $ voxi check several.voxi
  several.voxi:6:21: List Int has no Num instance
  several.voxi:9:34: expected Text, found Int
  several.voxi:12:26: expected Status, found Int
  several.voxi:17:19: expected Text, found Int
  several.voxi:14:19: note: label declares this result type
  several.voxi:21:11: expected Bool, found Int
  [1]

`when`, equations by cases, lambdas and pattern bindings must cover every
case; a case that cannot match is an error. Integer patterns are compared by
value, so `1_000` after `1000` and `-0` after `0` cannot match.

  $ voxi check coverage.voxi
  coverage.voxi:7:3: when does not cover Dead _
  coverage.voxi:7:8: note: this value has type Status
  coverage.voxi:14:5: unreachable case
  coverage.voxi:17:1: equations of both do not cover True True
  coverage.voxi:21:1: equations of sizes do not cover [_, _]
  coverage.voxi:26:3: binding does not cover Nothing; use when or try
  coverage.voxi:35:9: lambda does not cover Dead _
  coverage.voxi:46:5: unreachable case
  coverage.voxi:48:5: unreachable case
  [1]

A list is empty or a head and a tail, so `[a, b]` is a head and a tail whose
tail is a head and the empty list. A missing case prints as a list literal,
the shortest one that no case matches.

  $ voxi check lists.voxi
  lists.voxi:2:1: equations of one do not cover []
  lists.voxi:5:1: equations of short do not cover [_, _, _]
  lists.voxi:12:1: unreachable case
  lists.voxi:19:5: unreachable case
  lists.voxi:22:1: equations of firsts do not cover [0, 0]
  lists.voxi:28:1: equations of paired do not cover (False, []), (True, [_])
  lists.voxi:33:1: equations of inside do not cover Just [_]
  lists.voxi:37:1: equations of nested do not cover [[], _, _]
  lists.voxi:51:1: unreachable case
  [1]

`[x | xs]` is a head and a tail: `x` has the element type and `xs` the list
type. It covers every list but the empty one, so `[]` and `[x | xs]` cover a
list and a later `[x]` is unreachable. A binding to it can fail, and so does
not check.

  $ voxi check cons.voxi
  cons.voxi:4:1: unreachable case
  cons.voxi:7:1: equations of headless do not cover []
  cons.voxi:10:1: equations of two do not cover [_]
  cons.voxi:19:3: binding does not cover []; use when or try
  cons.voxi:35:21: expected Int, found List Int
  cons.voxi:38:16: expected List Int, found List (List Int)
  cons.voxi:37:30: note: prepend declares this result type
  cons.voxi:38:22: expected List (List Int), found Int
  cons.voxi:41:14: expected List Text, found List Int
  cons.voxi:40:28: note: texts declares this result type
  [1]

A missing case is a value that no case matches: where the cases test an
`Int` or a `Text`, it names the smallest non-negative integer or the shortest
text of `a`s that none of them names. Adding it as a case is never
unreachable, and the check then finds the next one.

  $ voxi check witnesses.voxi
  witnesses.voxi:2:1: equations of corner do not cover (0, 0)
  witnesses.voxi:6:1: equations of named do not cover ("aa", True)
  witnesses.voxi:11:1: equations of firsts do not cover [2, 0]
  witnesses.voxi:18:1: equations of shifted do not cover (1, 0)
  witnesses.voxi:23:1: equations of shifted_witness do not cover (3, 0)
  witnesses.voxi:29:1: equations of corner_witness do not cover (2, 0)
  witnesses.voxi:34:1: equations of named_witness do not cover ("aaa", True)
  [1]

A capability is in scope through the enclosing signature or a `with`.
Referencing a function value needs its capabilities where the reference is
written. A handler implements every operation, with the right types, and its
equations see the capabilities around it, not itself. An operation defined
twice is a duplicate.

  $ voxi check capabilities.voxi
  capabilities.voxi:6:13: Log.write needs capability Log, which is not in scope
  capabilities.voxi:5:1: note: note does not list Log in its context
  capabilities.voxi:12:15: logged needs capability Log, which is not in scope
  capabilities.voxi:11:1: note: caller does not list Log in its context
  capabilities.voxi:15:21: logged needs capability Log, which is not in scope
  capabilities.voxi:14:1: note: valued does not list Log in its context
  capabilities.voxi:22:3: handler for Log does not define flush
  capabilities.voxi:28:15: expected (), found Int
  capabilities.voxi:2:19: note: write declares this result type
  capabilities.voxi:38:8: with needs a handler, found Int
  capabilities.voxi:47:18: Console.print needs capability Console, which is not in scope
  capabilities.voxi:44:1: note: loud does not list Console in its context
  capabilities.voxi:59:5: duplicate declaration of write
  capabilities.voxi:57:5: note: first declared here
  [1]

Calls and function values pass on a requirement. Handler equations, local
functions and lambdas capture it. One branch or equation suffices, even in
a recursive group. Class constraints may go unused.

  $ voxi check required.voxi

A local handler can hide an incoming one even when its type becomes known
later. The recursive pair needs Console but only passes Net back and forth.
Net and Net.Net resolve to the same capability. Broken declarations get
only their original errors.

  $ voxi check unused.voxi
  unused.voxi:1:5: unknown module Missing
  unused.voxi:3:10: unused capability Net in the context of format
  unused.voxi:3:15: unused capability Process in the context of format
  unused.voxi:6:11: unused capability Net in the context of offline
  unused.voxi:14:10: unused capability Net in the context of masked
  unused.voxi:19:12: unused capability Net in the context of deferred
  unused.voxi:26:9: unused capability Net in the context of value
  unused.voxi:29:12: unused capability Net in the context of describe
  unused.voxi:32:8: unused capability Net in the context of loop
  unused.voxi:36:8: unused capability Net in the context of left
  unused.voxi:39:9: unused capability Net in the context of right
  unused.voxi:43:14: duplicate capability Net in the context of check
  unused.voxi:46:14: duplicate capability Net in the context of twice
  unused.voxi:49:8: unused capability Net in the context of main
  unused.voxi:53:11: unknown name missing
  unused.voxi:57:8: with needs a handler, found Int
  unused.voxi:63:15: expected (), found Int
  <std>/Console.voxi:4:19: note: print declares this result type
  [1]

Classes are resolved by type: instances, defaults, constraints in the
context, structural `Eq`, and the shape of instance heads.

  $ voxi check classes.voxi
  classes.voxi:20:10: duplicate instance Pretty Color
  classes.voxi:23:10: instance Pretty Int has no method pretty
  classes.voxi:28:14: Map needs a type that takes 1 more type argument, found Color
  classes.voxi:32:16: a has no Pretty instance
  classes.voxi:34:10: instance Eq is not allowed: Eq is built in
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
  records.voxi:10:30: expected Int, found Text
  records.voxi:13:23: Point has no field height
  records.voxi:16:18: Int has no field x
  records.voxi:19:46: cannot tell which record has field x
  records.voxi:27:17: expected Int, found Text
  records.voxi:33:7: Point takes 2 arguments, found 1
  [1]

`try` needs a `Result` with the same error type or a `Maybe`, returned by the
innermost function.

  $ voxi check try.voxi
  try.voxi:15:7: try cannot pass on error type Text: the function returns Result Int Int
  try.voxi:13:23: note: wrong_error declares this result type
  try.voxi:20:7: try on Maybe Int needs the function to return Maybe a, found Result Int Text
  try.voxi:18:27: note: maybe_in_result declares this result type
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

`main` takes the command-line arguments, returns `()` or an `Int` exit
status, and may only require standard capabilities.

  $ voxi check main_int.voxi

  $ voxi check main_text.voxi
  main_text.voxi:1:1: main must have type List Text -> () or List Text -> Int
  [1]

  $ voxi check main_bool.voxi
  main_bool.voxi:1:1: main must have type List Text -> () or List Text -> Int
  [1]

  $ voxi check main.voxi
  main.voxi:4:1: main must have type List Text -> () or List Text -> Int
  main.voxi:4:17: main may only require standard capabilities, not Audit
  main.voxi:4:24: main may only require standard capabilities, not Ord
  [1]

A test body is a `Bool`.

  $ voxi check tests.voxi
  tests.voxi:2:3: expected Bool, found Int
  [1]

`Eq` looks at every part of a type, so a function or a handler inside a
list, a `Maybe`, a tuple or a record is found.

  $ voxi check eq.voxi
  eq.voxi:12:20: List (List (Int -> Int)) has no Eq: an element holds a function
  eq.voxi:15:28: Maybe (Maybe (Int -> Int)) has no Eq: variant Just holds a function
  eq.voxi:18:24: (Int, Maybe (Int -> Int)) has no Eq: element 2 holds a function
  eq.voxi:21:15: Rec has no Eq: field done is a function
  eq.voxi:24:16: Store has no Eq: it is a handler
  eq.voxi:27:16: a has no Eq instance; add Eq a to the context
  [1]

A type variable takes the same number of type arguments everywhere it is
used, and a class constraint needs a variable of the kind of the class
parameter.

  $ voxi check kinds.voxi
  kinds.voxi:5:14: type variable a is used with different numbers of type arguments
  kinds.voxi:7:8: Eq applies to types that take no type arguments, but f takes 1 type argument
  kinds.voxi:10:14: type variable f is used with different numbers of type arguments
  kinds.voxi:13:9: Show applies to types that take no type arguments, but f takes 1 type argument
  kinds.voxi:18:10: type variable f is used with different numbers of type arguments
  [1]

A named type has `Eq` when its own definition holds no function or handler
and its type arguments have `Eq`; the definition is never unfolded, so a
nested type such as `B` is checked at once and a deep `Maybe` is not cut
short. A type variable applied to arguments never has `Eq`.

  $ voxi check eq_rules.voxi 2>&1 | cut -c 1-80
  eq_rules.voxi:15:17: f Int has no Eq: it is an application of type variable f
  eq_rules.voxi:18:21: f a has no Eq: it is an application of type variable f
  eq_rules.voxi:24:15: Fn Int has no Eq: variant Fn holds a function
  eq_rules.voxi:100:3: Maybe (Maybe (Maybe (Maybe (Maybe (Maybe (Maybe (Maybe (May

  $ voxi check eq_rules.voxi 2>&1 | grep -o 'has no Eq: variant Just.*'
  has no Eq: variant Just holds a function

The standard `Dict` and `Set` have no `Eq`, nor does a type that holds one,
directly, in a list, a tuple, a field, a variant, a type argument or an
alias's name for them. A generic `Eq a` function still checks and fails
where `a` is a dictionary, and so does `Dict.equal` on dictionaries of
dictionaries. Their entry lists keep `Eq`, and so do the primitives, `NaN`
included. The error names the first part of a type that fails, in
declaration order, whatever the reason.

  $ voxi check collections.voxi
  collections.voxi:22:14: Dict Int Int has no Eq: use Dict.equal to compare entries, or Dict.equal_by when the values have no Eq
  collections.voxi:25:15: Set Int has no Eq: use Set.equal to compare elements
  collections.voxi:28:16: List (Dict Int Int) has no Eq: an element holds a Dict
  collections.voxi:31:14: (Int, Set Int) has no Eq: element 2 holds a Set
  collections.voxi:34:13: Row has no Eq: field data holds a Dict
  collections.voxi:37:15: Event has no Eq: variant Saved holds a Dict
  collections.voxi:40:16: List (Maybe (Dict Int Int)) has no Eq: an element holds a Dict
  collections.voxi:43:13: Dict Int Int has no Eq: use Dict.equal to compare entries, or Dict.equal_by when the values have no Eq
  collections.voxi:46:17: Maybe (Set a) has no Eq: variant Just holds a Set
  collections.voxi:49:15: Dict Int Int has no Eq: use Dict.equal to compare entries, or Dict.equal_by when the values have no Eq
  collections.voxi:52:15: Tag (Dict Int Int) has no Eq: type argument 1 holds a Dict
  collections.voxi:55:15: Wrap (Dict Int) has no Eq: variant Wrap holds a Dict
  collections.voxi:58:17: Tree has no Eq: variant Branch holds a Set
  collections.voxi:81:13: First has no Eq: field x holds a Set
  collections.voxi:84:13: Alpha has no Eq: field x holds a Dict
  collections.voxi:87:12: Dict Int Int has no Eq: use Dict.equal to compare entries, or Dict.equal_by when the values have no Eq
  [1]

A type of the program named `Dict` is not the standard one and has `Eq`.

  $ voxi check own_dict.voxi

Kinds are inferred for all type declarations together, so a type may use one
declared after it, recursion works, and a type constructor may be given
without its arguments where one is expected.

  $ voxi check kind_order.voxi

A type of the wrong kind is rejected wherever it is written.

  $ voxi check kind_mismatch.voxi
  kind_mismatch.voxi:5:15: Wrap expects a type that takes 1 type argument, found Int
  kind_mismatch.voxi:8:10: Maybe takes 1 type argument, found 0
  kind_mismatch.voxi:11:10: Int takes no type arguments, found 1
  kind_mismatch.voxi:13:10: Wrap expects a type that takes 1 type argument, found Int
  kind_mismatch.voxi:16:10: Wrap expects a type that takes 1 type argument, found List Int
  kind_mismatch.voxi:23:26: type variable a is used with different numbers of type arguments
  kind_mismatch.voxi:25:14: type variable f is used with different numbers of type arguments
  [1]

An instance that defines a method twice is a duplicate declaration.

  $ voxi check duplicate_method.voxi
  duplicate_method.voxi:10:3: duplicate declaration of sz
  duplicate_method.voxi:8:3: note: first declared here
  [1]

`try` and `with` on a local whose type is not known yet wait until the end of
the declaration.

  $ voxi check deferred.voxi
  deferred.voxi:25:11: try on Maybe Int needs the function to return Maybe a, found Int
  deferred.voxi:31:10: with needs a handler, found a
  [1]

One mistake gives one error: an unknown name, a missing instance, a wrong
pattern or a failed unification does not produce more errors where its type
is used.

  $ voxi check recovery.voxi
  recovery.voxi:5:16: unknown name bogus
  recovery.voxi:8:15: unknown name bogus
  recovery.voxi:14:12: a has no Num instance; add Num a to the context
  recovery.voxi:19:5: expected Maybe Int, found Result a b
  recovery.voxi:25:12: unknown name bogus
  recovery.voxi:41:19: expected a Int, found Result Int Text
  recovery.voxi:37:18: note: twice declares this parameter type
  recovery.voxi:45:3: expected (), found Int
  [1]

Contexts in operation and method signatures, too many arguments, a
capability with type arguments, and an integer literal out of range.

  $ voxi check branches.voxi
  branches.voxi:2:3: an operation cannot have a context
  branches.voxi:5:3: a method cannot have a context
  branches.voxi:8:13: too many arguments: Int is not a function
  branches.voxi:10:9: capability Log takes no type arguments
  branches.voxi:14:8: integer literal out of range
  [1]
