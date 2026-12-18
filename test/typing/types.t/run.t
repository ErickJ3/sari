`sari check` type-checks every module after resolving its names. A program
that uses records, sum types, tuples, lists, classes with defaults and a
higher-kinded parameter, capabilities, handlers, `try`, local equations and
tests passes with no output.

  $ sari check ok.sari

A copy of links.sari whose `line` prints, while its signature does not name
`Console`, is rejected at the call.

  $ sari check links.sari
  links.sari:24:3: Console.print needs capability Console, which is not in scope
  links.sari:22:1: note: line does not list Console in its context
  [1]

Naming `Net` without a `use` grants no capability: `Net.get` in a function
whose signature does not list `Net` is the same error.

  $ sari check net_context.sari
  net_context.sari:3:8: Net.get needs capability Net, which is not in scope
  net_context.sari:1:1: note: fetch does not list Net in its context
  [1]

One error does not hide the others, and a wrong operand is reported once.

  $ sari check several.sari
  several.sari:6:21: List Int has no Num instance
  several.sari:9:34: expected Text, found Int
  several.sari:12:26: expected Status, found Int
  several.sari:17:19: expected Text, found Int
  several.sari:14:19: note: label declares this result type
  several.sari:21:11: expected Bool, found Int
  [1]

`when`, equations by cases, lambdas and pattern bindings must cover every
case; a case that cannot match is an error. Integer patterns are compared by
value, so `1_000` after `1000` and `-0` after `0` cannot match.

  $ sari check coverage.sari
  coverage.sari:7:3: when does not cover Dead _
  coverage.sari:7:8: note: this value has type Status
  coverage.sari:14:5: unreachable case
  coverage.sari:17:1: equations of both do not cover True True
  coverage.sari:21:1: equations of sizes do not cover [_, _]
  coverage.sari:26:3: binding does not cover Nothing; use when or try
  coverage.sari:35:9: lambda does not cover Dead _
  coverage.sari:46:5: unreachable case
  coverage.sari:48:5: unreachable case
  [1]

A list is empty or a head and a tail, so `[a, b]` is a head and a tail whose
tail is a head and the empty list. A missing case prints as a list literal,
the shortest one that no case matches.

  $ sari check lists.sari
  lists.sari:2:1: equations of one do not cover []
  lists.sari:5:1: equations of short do not cover [_, _, _]
  lists.sari:12:1: unreachable case
  lists.sari:19:5: unreachable case
  lists.sari:22:1: equations of firsts do not cover [0, 0]
  lists.sari:28:1: equations of paired do not cover (False, []), (True, [_])
  lists.sari:33:1: equations of inside do not cover Just [_]
  lists.sari:37:1: equations of nested do not cover [[], _, _]
  lists.sari:51:1: unreachable case
  [1]

`[x | xs]` is a head and a tail: `x` has the element type and `xs` the list
type. It covers every list but the empty one, so `[]` and `[x | xs]` cover a
list and a later `[x]` is unreachable. A binding to it can fail, and so does
not check.

  $ sari check cons.sari
  cons.sari:4:1: unreachable case
  cons.sari:7:1: equations of headless do not cover []
  cons.sari:10:1: equations of two do not cover [_]
  cons.sari:19:3: binding does not cover []; use when or try
  cons.sari:35:21: expected Int, found List Int
  cons.sari:38:16: expected List Int, found List (List Int)
  cons.sari:37:30: note: prepend declares this result type
  cons.sari:38:22: expected List (List Int), found Int
  cons.sari:41:14: expected List Text, found List Int
  cons.sari:40:28: note: texts declares this result type
  [1]

A missing case is a value that no case matches: where the cases test an
`Int` or a `Text`, it names the smallest non-negative integer or the shortest
text of `a`s that none of them names. Adding it as a case is never
unreachable, and the check then finds the next one.

  $ sari check witnesses.sari
  witnesses.sari:2:1: equations of corner do not cover (0, 0)
  witnesses.sari:6:1: equations of named do not cover ("aa", True)
  witnesses.sari:11:1: equations of firsts do not cover [2, 0]
  witnesses.sari:18:1: equations of shifted do not cover (1, 0)
  witnesses.sari:23:1: equations of shifted_witness do not cover (3, 0)
  witnesses.sari:29:1: equations of corner_witness do not cover (2, 0)
  witnesses.sari:34:1: equations of named_witness do not cover ("aaa", True)
  [1]

A capability is in scope through the enclosing signature or a `with`.
Referencing a function value needs its capabilities where the reference is
written. A handler implements every operation, with the right types, and its
equations see the capabilities around it, not itself. An operation defined
twice is a duplicate.

  $ sari check capabilities.sari
  capabilities.sari:6:13: Log.write needs capability Log, which is not in scope
  capabilities.sari:5:1: note: note does not list Log in its context
  capabilities.sari:12:15: logged needs capability Log, which is not in scope
  capabilities.sari:11:1: note: caller does not list Log in its context
  capabilities.sari:15:21: logged needs capability Log, which is not in scope
  capabilities.sari:14:1: note: valued does not list Log in its context
  capabilities.sari:22:3: handler for Log does not define flush
  capabilities.sari:28:15: expected (), found Int
  capabilities.sari:2:19: note: write declares this result type
  capabilities.sari:38:8: with needs a handler, found Int
  capabilities.sari:47:18: Console.print needs capability Console, which is not in scope
  capabilities.sari:44:1: note: loud does not list Console in its context
  capabilities.sari:59:5: duplicate declaration of write
  capabilities.sari:57:5: note: first declared here
  [1]

Calls and function values pass on a requirement. Handler equations, local
functions and lambdas capture it. One branch or equation suffices, even in
a recursive group. Class constraints may go unused.

  $ sari check required.sari

A local handler can hide an incoming one even when its type becomes known
later. The recursive pair needs Console but only passes Net back and forth.
Net and Net.Net resolve to the same capability. Broken declarations get
only their original errors.

  $ sari check unused.sari
  unused.sari:1:5: unknown module Missing
  unused.sari:3:10: unused capability Net in the context of format
  unused.sari:3:15: unused capability Process in the context of format
  unused.sari:6:11: unused capability Net in the context of offline
  unused.sari:14:10: unused capability Net in the context of masked
  unused.sari:19:12: unused capability Net in the context of deferred
  unused.sari:26:9: unused capability Net in the context of value
  unused.sari:29:12: unused capability Net in the context of describe
  unused.sari:32:8: unused capability Net in the context of loop
  unused.sari:36:8: unused capability Net in the context of left
  unused.sari:39:9: unused capability Net in the context of right
  unused.sari:43:14: duplicate capability Net in the context of check
  unused.sari:46:14: duplicate capability Net in the context of twice
  unused.sari:49:8: unused capability Net in the context of main
  unused.sari:53:11: unknown name missing
  unused.sari:57:8: with needs a handler, found Int
  unused.sari:63:15: expected (), found Int
  <std>/Console.sari:4:19: note: print declares this result type
  [1]

Classes are resolved by type: instances, defaults, constraints in the
context, structural `Eq`, and the shape of instance heads.

  $ sari check classes.sari
  classes.sari:20:10: duplicate instance Pretty Color
  classes.sari:23:10: instance Pretty Int has no method pretty
  classes.sari:28:14: Map needs a type that takes 1 more type argument, found Color
  classes.sari:32:16: a has no Pretty instance
  classes.sari:34:10: instance Eq is not allowed: Eq is built in
  classes.sari:37:10: instance Show Int must be declared in the module of Show or of Int
  classes.sari:40:17: an instance is for a named type applied to distinct type variables
  classes.sari:44:15: a has no Ord instance; add Ord a to the context
  classes.sari:47:17: a has no Show instance; add Show a to the context
  classes.sari:50:19: Color has no Show instance
  classes.sari:53:24: Event has no Eq: field done is a function
  classes.sari:56:17: Int -> Int has no Eq: it is a function
  classes.sari:59:49: List a has no Show instance
  classes.sari:62:20: Text has no Num instance
  classes.sari:64:29: type variable b does not occur in the type
  classes.sari:67:12: class Pretty applies to one type variable
  [1]

A field is looked up in the record type of its target, once that type is
known.

  $ sari check records.sari
  records.sari:10:30: expected Int, found Text
  records.sari:13:23: Point has no field height
  records.sari:16:18: Int has no field x
  records.sari:19:46: cannot tell which record has field x
  records.sari:27:17: expected Int, found Text
  records.sari:33:7: Point takes 2 arguments, found 1
  [1]

`try` needs a `Result` with the same error type or a `Maybe`, returned by the
innermost function.

  $ sari check try.sari
  try.sari:15:7: try cannot pass on error type Text: the function returns Result Int Int
  try.sari:13:23: note: wrong_error declares this result type
  try.sari:20:7: try on Maybe Int needs the function to return Maybe a, found Result Int Text
  try.sari:18:27: note: maybe_in_result declares this result type
  try.sari:24:21: try needs a Result or a Maybe, found Int
  try.sari:32:7: try outside a function
  [1]

Local bindings and local equations have one type, and a discarded value must
be `()`.

  $ sari check locals.sari
  locals.sari:4:13: expected Int, found Text
  locals.sari:22:3: expected (), found Int
  locals.sari:26:1: parameters has 2 parameters, but its type Int -> Int takes 1
  locals.sari:30:1: equations of cases have different numbers of parameters
  [1]

`main` takes the command-line arguments, returns `()` or an `Int` exit
status, and may only require standard capabilities.

  $ sari check main_int.sari

  $ sari check main_text.sari
  main_text.sari:1:1: main must have type List Text -> () or List Text -> Int
  [1]

  $ sari check main_bool.sari
  main_bool.sari:1:1: main must have type List Text -> () or List Text -> Int
  [1]

  $ sari check main.sari
  main.sari:4:1: main must have type List Text -> () or List Text -> Int
  main.sari:4:17: main may only require standard capabilities, not Audit
  main.sari:4:24: main may only require standard capabilities, not Ord
  [1]

A test body is a `Bool`.

  $ sari check tests.sari
  tests.sari:2:3: expected Bool, found Int
  [1]

`Eq` looks at every part of a type, so a function or a handler inside a
list, a `Maybe`, a tuple or a record is found.

  $ sari check eq.sari
  eq.sari:12:20: List (List (Int -> Int)) has no Eq: an element holds a function
  eq.sari:15:28: Maybe (Maybe (Int -> Int)) has no Eq: variant Just holds a function
  eq.sari:18:24: (Int, Maybe (Int -> Int)) has no Eq: element 2 holds a function
  eq.sari:21:15: Rec has no Eq: field done is a function
  eq.sari:24:16: Store has no Eq: it is a handler
  eq.sari:27:16: a has no Eq instance; add Eq a to the context
  [1]

A type variable takes the same number of type arguments everywhere it is
used, and a class constraint needs a variable of the kind of the class
parameter.

  $ sari check kinds.sari
  kinds.sari:5:14: type variable a is used with different numbers of type arguments
  kinds.sari:7:8: Eq applies to types that take no type arguments, but f takes 1 type argument
  kinds.sari:10:14: type variable f is used with different numbers of type arguments
  kinds.sari:13:9: Show applies to types that take no type arguments, but f takes 1 type argument
  kinds.sari:18:10: type variable f is used with different numbers of type arguments
  [1]

A named type has `Eq` when its own definition holds no function or handler
and its type arguments have `Eq`; the definition is never unfolded, so a
nested type such as `B` is checked at once and a deep `Maybe` is not cut
short. A type variable applied to arguments never has `Eq`.

  $ sari check eq_rules.sari 2>&1 | cut -c 1-80
  eq_rules.sari:15:17: f Int has no Eq: it is an application of type variable f
  eq_rules.sari:18:21: f a has no Eq: it is an application of type variable f
  eq_rules.sari:24:15: Fn Int has no Eq: variant Fn holds a function
  eq_rules.sari:100:3: Maybe (Maybe (Maybe (Maybe (Maybe (Maybe (Maybe (Maybe (May

  $ sari check eq_rules.sari 2>&1 | grep -o 'has no Eq: variant Just.*'
  has no Eq: variant Just holds a function

The standard `Dict` and `Set` have no `Eq`, nor does a type that holds one,
directly, in a list, a tuple, a field, a variant, a type argument or an
alias's name for them. A generic `Eq a` function still checks and fails
where `a` is a dictionary, and so does `Dict.equal` on dictionaries of
dictionaries. Their entry lists keep `Eq`, and so do the primitives, `NaN`
included. The error names the first part of a type that fails, in
declaration order, whatever the reason.

  $ sari check collections.sari
  collections.sari:22:14: Dict Int Int has no Eq: use Dict.equal to compare entries, or Dict.equal_by when the values have no Eq
  collections.sari:25:15: Set Int has no Eq: use Set.equal to compare elements
  collections.sari:28:16: List (Dict Int Int) has no Eq: an element holds a Dict
  collections.sari:31:14: (Int, Set Int) has no Eq: element 2 holds a Set
  collections.sari:34:13: Row has no Eq: field data holds a Dict
  collections.sari:37:15: Event has no Eq: variant Saved holds a Dict
  collections.sari:40:16: List (Maybe (Dict Int Int)) has no Eq: an element holds a Dict
  collections.sari:43:13: Dict Int Int has no Eq: use Dict.equal to compare entries, or Dict.equal_by when the values have no Eq
  collections.sari:46:17: Maybe (Set a) has no Eq: variant Just holds a Set
  collections.sari:49:15: Dict Int Int has no Eq: use Dict.equal to compare entries, or Dict.equal_by when the values have no Eq
  collections.sari:52:15: Tag (Dict Int Int) has no Eq: type argument 1 holds a Dict
  collections.sari:55:15: Wrap (Dict Int) has no Eq: variant Wrap holds a Dict
  collections.sari:58:17: Tree has no Eq: variant Branch holds a Set
  collections.sari:81:13: First has no Eq: field x holds a Set
  collections.sari:84:13: Alpha has no Eq: field x holds a Dict
  collections.sari:87:12: Dict Int Int has no Eq: use Dict.equal to compare entries, or Dict.equal_by when the values have no Eq
  [1]

A type of the program named `Dict` is not the standard one and has `Eq`.

  $ sari check own_dict.sari

Kinds are inferred for all type declarations together, so a type may use one
declared after it, recursion works, and a type constructor may be given
without its arguments where one is expected.

  $ sari check kind_order.sari

A type of the wrong kind is rejected wherever it is written.

  $ sari check kind_mismatch.sari
  kind_mismatch.sari:5:15: Wrap expects a type that takes 1 type argument, found Int
  kind_mismatch.sari:8:10: Maybe takes 1 type argument, found 0
  kind_mismatch.sari:11:10: Int takes no type arguments, found 1
  kind_mismatch.sari:13:10: Wrap expects a type that takes 1 type argument, found Int
  kind_mismatch.sari:16:10: Wrap expects a type that takes 1 type argument, found List Int
  kind_mismatch.sari:23:26: type variable a is used with different numbers of type arguments
  kind_mismatch.sari:25:14: type variable f is used with different numbers of type arguments
  [1]

An instance that defines a method twice is a duplicate declaration.

  $ sari check duplicate_method.sari
  duplicate_method.sari:10:3: duplicate declaration of sz
  duplicate_method.sari:8:3: note: first declared here
  [1]

`try` and `with` on a local whose type is not known yet wait until the end of
the declaration.

  $ sari check deferred.sari
  deferred.sari:25:11: try on Maybe Int needs the function to return Maybe a, found Int
  deferred.sari:31:10: with needs a handler, found a
  [1]

One mistake gives one error: an unknown name, a missing instance, a wrong
pattern or a failed unification does not produce more errors where its type
is used.

  $ sari check recovery.sari
  recovery.sari:5:16: unknown name bogus
  recovery.sari:8:15: unknown name bogus
  recovery.sari:14:12: a has no Num instance; add Num a to the context
  recovery.sari:19:5: expected Maybe Int, found Result a b
  recovery.sari:25:12: unknown name bogus
  recovery.sari:41:19: expected a Int, found Result Int Text
  recovery.sari:37:18: note: twice declares this parameter type
  recovery.sari:45:3: expected (), found Int
  [1]

Contexts in operation and method signatures, too many arguments, a
capability with type arguments, and an integer literal out of range.

  $ sari check branches.sari
  branches.sari:2:3: an operation cannot have a context
  branches.sari:5:3: a method cannot have a context
  branches.sari:8:13: too many arguments: Int is not a function
  branches.sari:10:9: capability Log takes no type arguments
  branches.sari:14:8: integer literal out of range
  [1]
