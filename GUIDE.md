# Getting started

This guide installs `sari` from this repository, then checks, runs, tests and builds `examples/setting.sari`, a small filter that reads `key=value` lines on its standard input and prints the value of one key.

## What you need

- OCaml 5 and dune 3.16 or newer, installed with [opam](https://opam.ocaml.org). The compiler uses only the OCaml distribution and its `unix` library, so dune is the only package to install.
- libcurl with its headers, the HTTP client behind `Net.get`. macOS ships it with Xcode's command line tools. On Debian and Ubuntu, install `libcurl4-openssl-dev`; on Fedora, `libcurl-devel`.
- A C11 compiler, for `sari build` only. It runs the command in `$CC`, or `cc` when `CC` is not set. Xcode's command line tools give macOS a `cc`; on Linux, install `gcc` or `clang`.

```sh
opam install dune
```

## Build and install

From the root of the repository:

```sh
opam exec -- dune build
opam exec -- dune install
```

`dune install` copies `sari` into the `bin` directory of the current opam switch, which is on your `PATH` once `eval $(opam env)` has run. To put it somewhere else, pass a prefix, as in `dune install --prefix ~/.local`. The standard library and the C runtime are built into the executable, so the installed file needs nothing else.

You can also skip the install and use the build directly, as `_build/default/bin/main.exe` or `opam exec -- dune exec sari --`.

`sari --help` lists the commands:

```console
$ sari --help
usage: sari [--rich-errors | --short-errors] FILE [ARGS...]
       sari [--rich-errors | --short-errors] COMMAND [ARGS...]

Run and check:
  check   type-check a file, or every source of a package
  run     run the main of a file on the interpreter, same as sari FILE
  test    run the tests of a file or of a package
  build   compile a file to an executable with the C compiler

Packages:
  init    create a package in a new directory
  fetch   download the dependencies of a package
  update  fetch one dependency again and pin its new ref

Tools:
  doc     print the exports of a module with their doc comments
  fmt     print a file in the canonical layout, or check or fix it
  lsp     serve the language server on stdin and stdout
  lex     print the tokens of a file
  parse   print the syntax tree of a file

Errors show their source line and an underline when standard error is a
terminal, one line each otherwise; --rich-errors and --short-errors force
either form. The C compiler is $CC, or cc when CC is not set. With
SARI_TIMINGS set, every command prints the time of each compiler phase.

Run sari COMMAND --help for the flags of one command.
```

## The filter

`examples/setting.sari` has this entry point:

```sari fragment
main : Stdin, Stdout, Stderr => List Text -> Int
```

The capabilities before `=>` are the only effects `main` can have: reading lines from the standard input and writing to the standard output and the standard error. The `Int` it returns is the exit status.

The filter takes one argument, the key to look up. If the input has that key, it writes the value and a newline to the standard output and exits with 0. Blank lines and lines starting with `#` are skipped, spaces around keys and values are trimmed, and the first line with the key wins. If the key is missing, a line has no `=`, or the arguments are wrong, it writes nothing to the standard output, one line to the standard error, and exits with 1.

## Check it

`sari check` type-checks the file and the modules it uses. It prints nothing and exits with 0 when there are no errors:

```console
$ sari check examples/setting.sari
$ echo $?
0
```

## Test it

The `test` declarations at the end of the file cover the line parser. `sari test` runs them on the interpreter:

```console
$ sari test examples/setting.sari
ok blank lines and comments are skipped
ok keys and values are trimmed and keep every = after the first
ok the first line with the key wins
ok a line without = or with an empty key is reported by number
4 passed, 0 failed
```

## Run it

`sari FILE` runs `main` on the interpreter, passing on the arguments after the file name. `sari run FILE` does the same, for a file named like a command. `examples/settings.txt` holds a host, a comment, a blank line and a port:

```console
$ sari examples/setting.sari port < examples/settings.txt
8080
$ sari examples/setting.sari host < examples/settings.txt
example.org
$ sari examples/setting.sari user < examples/settings.txt
setting: missing "user"
$ echo $?
1
$ sari examples/setting.sari
setting: usage: setting KEY < FILE
```

## Build it

`sari build` compiles the program to C and then, with the C compiler, to an executable named after the file. The executable writes the same output and exits with the same status as `sari FILE`:

```console
$ sari build examples/setting.sari
$ printf 'port=8080\n' | ./setting port
8080
$ printf 'port 8080\n' | ./setting port
setting: line 1: expected key=value
$ echo $?
1
```

Only the value reaches the standard output, so a shell script can capture it and check the exit status for a missing setting:

```console
$ port=$(./setting port < examples/settings.txt) && echo "connecting to port $port"
connecting to port 8080
```

`--debug` builds an executable that also checks its own memory, and `-o` names the output:

```console
$ sari build --debug examples/setting.sari -o setting-debug
$ ./setting-debug port < examples/settings.txt
8080
```

A large program builds faster with `--jobs N`, which splits the C into units and runs up to N C compilers at once. The executable behaves the same, though a call between units can be slower, so the default stays one C file:

```console
$ sari build --jobs 4 examples/setting.sari
```

A program whose `main` names `Net` links libcurl: `sari build` adds `-lcurl` to the C compiler's flags, and the first line of the `--emit-c` file says so, for compiling that file by hand:

```console
$ sari build --emit-c examples/links.sari
$ head -1 links.c
/* Uses libcurl for Net: link with -lcurl. */
$ cc -O2 -std=c11 -ffp-contract=off -o links links.c -lm -pthread -lcurl
```

If libcurl lives where the C compiler does not look, give its place in `CC`, as in `CC="cc -I/opt/curl/include -L/opt/curl/lib"`. Every other program builds without libcurl.

Without a C compiler, `sari build` says so and exits with 1:

```console
$ CC=no-such-cc sari build examples/setting.sari
sh: no-such-cc: command not found
sari: no C compiler found (no-such-cc); set CC
```

## Pass on a failure with try

`lookup` in the filter reads `pair = try entry number line`. `try` takes a `Result` or a `Maybe`. On `Ok value` or `Just value` it gives the value and the function goes on. On `Err` or `Nothing` the function returns that failure at once:

```sari
use Text.Parse as Parse

type Problem
  = NotANumber Text

number : Text -> Result Int Problem
number text =
  when Parse.int text is
    Just n -> Ok n
    Nothing -> Err (NotANumber text)

total : Text -> Text -> Result Int Problem
total a b = Ok (try number a + try number b)

first_even : List Int -> Maybe Int
first_even items =
  n = try List.find (\x -> x % 2 == 0) items
  Just (n * 10)

describe : Result Int Problem -> Text
describe result =
  when result is
    Ok n -> "{n}"
    Err (NotANumber text) -> "not a number: {text}"

main : Console => List Text -> ()
main _ =
  Console.print (describe (total "1" "2"))
  Console.print (describe (total "1" "x"))
  when first_even [3, 4] is
    Just n -> Console.print "{n}"
    Nothing -> Console.print "none"
```

```text
3
not a number: x
40
```

`try` passes the failure to the innermost function around it, which may be a local equation or a lambda. That function must return the same kind of value: a `Maybe` for a `Maybe`, and a `Result` with the same error type for a `Result`. `try` never converts an error, so a `Result Int Problem` cannot pass through a function that returns `Result Int Text`. Convert it first with `Result.map_error`:

```sari next.sari
use Text.Parse as Parse

type Problem
  = NotANumber Text

number : Text -> Result Int Problem
number text =
  when Parse.int text is
    Just n -> Ok n
    Nothing -> Err (NotANumber text)

next : Text -> Result Int Text
next text = Ok (try number text + 1)
```

```text
next.sari:13:17: try cannot pass on error type Problem: the function returns Result Int Text
next.sari:12:16: note: next declares this result type
```

## Supply a capability with with

A function that names a capability in its context, such as `greet : Log => Text -> ()`, takes it from its caller. `with` supplies one inside a function: it takes a handler, a value built with `where`, and every line after it in the same block sees that handler. When the block ends, the handler is gone. A second `with` of the same capability hides the first until its own block ends:

```sari
capability Log
  write : Text -> ()

to_console : Console => Text -> Log
to_console prefix =
  Log where
    write message = Console.print "{prefix}{message}"

quiet : Log
quiet =
  Log where
    write _ = ()

greet : Log => Text -> ()
greet name = Log.write "hello, {name}"

main : Console => List Text -> ()
main _ =
  with to_console "[main] "
  greet "Ana"
  if True then
    with quiet
    greet "nobody"
  else ()
  greet "Bo"
```

```text
[main] hello, Ana
[main] hello, Bo
```

A handler's equations see the capabilities in scope where the handler is written, so a handler can wrap the one it hides. Inside `prefixed`, `Log.write` is the outer `Log`, and each `with` adds a prefix to what the previous handler writes:

```sari
capability Log
  write : Text -> ()

to_console : Console => Log
to_console =
  Log where
    write message = Console.print message

prefixed : Log => Text -> Log
prefixed prefix =
  Log where
    write message = Log.write "{prefix}{message}"

main : Console => List Text -> ()
main _ =
  with to_console
  Log.write "plain"
  with prefixed "a: "
  Log.write "once"
  with prefixed "b: "
  Log.write "twice"
```

```text
plain
a: once
a: b: twice
```

## Let a function check one URL

The link checker in [examples/links.sari](examples/links.sari) uses `Net` and `Timer` to check any URL. Suppose several functions only need to check the same site. Give them a `Probe` with one operation, `inspect`. The caller chooses the URL when it builds the handler.

Copy `examples/links.sari` to `Links.sari` in a fresh directory. Save this as `probe.sari` beside it and run `sari probe.sari`.

```sari probe.sari
use Links

capability Probe
  inspect : () -> Links.Status

target : Net, Timer => Text -> Probe
target url =
  Probe where
    inspect () = (Links.check url).status

healthy : Probe => () -> Bool
healthy () =
  when Probe.inspect () is
    Links.Alive _ _ -> True
    Links.Dead _ -> False

main : Console => List Text -> ()
main _ =
  with Net.offline, Timer.fixed 0
  with target "https://example.org"
  Console.print (if healthy () then "up" else "down")
```

```text
down
```

`target` captures the URL and the two handlers in scope. Here `Net.offline` makes the check fail without sending a request. `healthy` can call `Probe.inspect ()`, but it cannot choose another URL or call `Net.get` or `Timer.sleep` directly.

## Capture bindings in a function

A lambda or a local equation can use any name in scope where it is written. It keeps the value that name had there, wherever it is called later. `scaler` returns a lambda that keeps `factor`, and `add_rate` keeps the `rate` of `main`:

```sari
scaler : Int -> Int -> Int
scaler factor = \x -> x * factor

main : Console => List Text -> ()
main _ =
  rate = 3
  triple = scaler rate
  add_rate x = x + rate
  shadowed =
    rate = 100
    add_rate rate
  Console.print "{triple 5} {add_rate 1} {shadowed}"
  List.each (\rate -> Console.print "{rate}") [7, 8]
```

```text
15 4 103
7
8
```

The block of `shadowed` declares its own `rate`, which hides the outer one up to the end of that block. `add_rate` still adds 3, because it captured the `rate` in scope where it was written; the inner `rate` only reaches it as the argument. A lambda's parameter also hides an outer name, so `rate` inside the last lambda is each element of the list. A name cannot be declared twice in the same block: a second `rate = 10` next to the first is an error, `duplicate declaration of rate`, not a new value.

## Start a package

`sari init NAME` creates a directory `NAME` holding a package of that name: the manifest `sari.pkg` and `main.sari`, an entry point that prints a greeting and a test of it. Everything above works on it:

```console
$ sari init Shop
$ cd Shop
$ cat sari.pkg
package Shop
$ sari main.sari
Hello from Shop!
$ sari test main.sari
ok greeting names the package
1 passed, 0 failed
```

`NAME` is a package name, so it starts with an upper-case letter and may not be the name of a standard module. `sari init` never overwrites anything: when anything named `NAME` already exists, it says so, writes nothing and exits with 1.

`sari fmt --check .` lists the sources of the package that are not in the canonical layout, and `sari fmt --write .` rewrites them in place. Nested packages and fetched dependencies are left alone:

```console
$ printf 'width : Int\nwidth = 1+2\n' > Size.sari
$ sari fmt --check .
Size.sari: not formatted, run sari fmt --write
$ sari fmt --write .
$ sari fmt --check .
```

`--write` only replaces files whose layout changes, keeping their permissions. It refuses a file with errors, a read-only file and a symbolic link, leaves each one unchanged, names it and exits with 1.

`sari test` also takes a directory: it runs the tests of every source of the package, file by file in path order. A failing test shows where it is and, when its body is an equality, the value on each side. After changing the greeting to `"Hello, {name}!"`:

```console
$ sari test .
FAIL main.sari:7 greeting names the package
  left:  "Hello, Shop!"
  right: "Hello from Shop!"
0 passed, 1 failed
```

`--filter TEXT` runs only the tests whose name contains `TEXT`, so a failing test can be rerun alone while editing, and `--list` shows which tests a filter selects without running them:

```console
$ sari test --list --filter greeting .
main.sari:7 greeting names the package
```

## Pin dependencies with sari.lock

A package can require another from a git repository at a tag, a branch or a commit, with a line such as `require Http git "https://example.com/http.git" "v1.2.0"` in `sari.pkg`. `sari check` never touches the network, so the package must be fetched first. `sari fetch` downloads every git package the manifests reach into a cache, and writes `sari.lock` next to `sari.pkg`, one line per git package with the commit its ref named:

```text
Http https://example.com/http.git v1.2.0 3f2a9c...
```

The last word is the full commit. From then on `sari fetch` reuses that commit while the line matches the requirement, so a tag moved upstream changes nothing. `sari update Http` fetches `Http` again, pins the commit its ref names now and keeps every other line. `sari fetch --locked` downloads exactly the commits the lock names and never writes it. It fails when the lock is missing or does not match the manifests, which makes it the command for a fresh checkout or a CI machine.

Commit `sari.lock` with `sari.pkg`, so that everyone checks and builds the same code. Path packages have no line in it, and only the lock of the package you run the command in counts. The cache is not part of the package: it lives in `$SARI_CACHE`, else `$XDG_CACHE_HOME/sari`, else `$HOME/.cache/sari`.

## Complete in an editor

`sari lsp` completes what the text before the caret asks for, one group at a time. After `.` on a module name, an alias such as `Parse` from `use Text.Parse as Parse`, or a standard module reached without a `use` such as `Text`, it lists what the module exports and its submodules. After `.` on any other expression whose type is a known record, such as `report.`, it lists the record's fields. Anywhere else it lists the bindings in scope at the caret, innermost first, then the top-level names of the file; a binding hidden by an inner one of the same name is not listed. Each item shows its signature. Other modules are read from the editor's unsaved buffers when they are open, so a function just added to one is offered before it is saved.

A line being typed rarely parses: `Text.` ends with a dot that needs a name. When no word touches the caret, the server checks a copy of the buffer with a placeholder name at the caret, so `Text.` reads as a complete expression. An error elsewhere in the file does not stop completion, since the parser starts again at the next declaration, but a declaration broken before the caret, such as an unclosed parenthesis, can hide the bindings that follow it.

## Look up a module

`sari doc MODULE` prints what a module exports, in the order of its file: each signature, type, capability and class with the comment lines right above it. It finds the standard modules from anywhere, and inside a package the package's own modules and those of the packages it requires, as a `use` would:

```console
$ sari doc Text.Parse
-- The integer an optional - and ASCII digits spell, or Nothing for anything
-- else or a value outside 64 bits. int "-12" == Just -12
int : Text -> Maybe Int

-- The nearest Float to a JSON number, or Nothing for any other spelling or a
-- value too large. float "1e-3" == Just 0.001
float : Text -> Maybe Float
```

To document your own function, write comment lines right above its signature, with no blank line in between. Hover in an editor shows the same text as `sari doc`.

## The Json package

`packages/json` is a package written in Sari that parses JSON. A program takes it with `require Json path "DIR"` in its manifest, where `DIR` leads to `packages/json`. `Json.sari` holds the value type, `Json/Parse.sari` the parser, and `Tests.sari`, which only the package can use, its tests. Its `README.md` describes the values and the errors:

```console
$ sari test packages/json
ok an integer spelling gives its Int
...
39 passed, 0 failed
```

## Run the test suite

From the root of the repository, `dune test` runs the compiler's tests, including every program of `test/conformance/` on both the interpreter and native executables. It prints nothing when they all pass:

```sh
opam exec -- dune test
```
