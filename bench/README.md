# Benchmarks

Each benchmark lives in its own directory, `bench/NAME/`:

- `NAME.sari` and `NAME.c`, both written by hand, run the same algorithm.
- Both take the problem size in decimal as their only argument, print the same checksum on one line of stdout and exit 0.
- `size` holds the default size, at which the native Sari build ran in about one second when the benchmark was added.
- `test-size` holds a small size for the tests.

The C version is plain C11 with only the standard library, built with `cc -O2`. It is idiomatic C without micro-optimizations, and it allocates where the algorithm allocates.

At the test size, `bench.t` runs each benchmark built with `sari build`, under `sari run` and in C, and checks that the three checksums agree.

## Running

After `dune build`, from the repository root:

```sh
sh bench/run.sh
```

For each benchmark, the runner builds the Sari program with `sari build` and with `sari build --debug`, and the C program with `cc -O2`. It runs the native build, the interpreter (`sari run`) and the C program at the size in `size`, and stops if their checksums differ. A full run takes about 10 minutes on an M1 Pro, mostly in the interpreter.

It writes `bench/results/COMMIT.txt`, where `COMMIT` is the short hash of the checked-out commit, with the machine, OS, C compiler and date at the top. For each benchmark and implementation, the file has the best wall time of 3 runs in seconds and the smallest peak resident set size of the 3 runs in KiB, both measured with `/usr/bin/time` (`-l` on macOS, `-v` on Linux). Below that come the counts that `SARI_RC_STATS=1` makes the `--debug` build print: objects allocated, cells reused, dups and drops. The `--debug` build runs at the test size, because it never frees memory and would run out of it at the full size.

The runner then compares the file with the results of the most recent earlier commit in `bench/results/` and prints, for each benchmark and implementation, the new time and memory divided by the old.

The options are:

- `--results DIR` writes and compares results in `DIR` instead of `bench/results/`.
- `--test-size` runs each benchmark at its test size.
- `--sanitize` builds each benchmark at its test size with `CC` set to AddressSanitizer and UndefinedBehaviorSanitizer, the flags of `dune build @sanitize`. It runs the native build, the `--debug` build and the C program, fails on any sanitizer report, and writes no results.
- `--no-interp` skips building and running the interpreter and leaves its rows out of the results, which still check that the native build and the C program print the same checksum; a comparison with a file that has interpreter rows lists only the rows both have.
- Names after the options, such as `sh bench/run.sh rbtree deriv`, run only those benchmarks.

`SARI` names the compiler. It defaults to `_build/default/bin/main.exe`.

`run.t` runs the runner on `nqueens` at its test size with a stand-in `git`, and checks the results file and the comparison table.

| Benchmark     | Measures          | Checksum                                                                                                                                                 |
| ------------- | ----------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `binarytrees` | Allocation        | Node count over every tree in the classic benchmark: bottom-up trees, a stretch tree, a long-lived tree and many short-lived ones                        |
| `cfold`       | Tree rebuilding   | Node count after reassociating and constant folding the Koka and Perceus expression tree of depth 16, summed over `N` runs                               |
| `closures`    | Closures          | Running total after `N` steps, each building a partial application and a lambda, composing them into a closure that captures both, and calling it        |
| `deriv`       | Tree rebuilding   | Node count of the `N`th derivative of `x^x`, simplified as in the Koka and Perceus benchmark                                                             |
| `dispatch`    | Class dispatch    | Running total after `N` rounds of calling two class methods, through a polymorphic function, on a square, a rectangle and a circle                       |
| `dispatchmod` | Class dispatch    | Same total as `dispatch`, with the loop calling `visit` across a module boundary. Both benchmarks share the C program and input sizes                    |
| `fib`         | Non-tail calls    | Naive doubly recursive Fibonacci of `N` on `Int`, with no memoization                                                                                    |
| `floatmath`   | Float arithmetic  | Sum of the Mandelbrot escape counts, at most 50 each, over an `N` by `N` grid of the rectangle from -2-1.25i to 0.5+1.25i                                |
| `intmath`     | Int arithmetic    | Hash, wrapping like `Int`, of `N` steps of a 64-bit LCG, each mixing in a quotient of the state and the Collatz step count of its remainder              |
| `nqueens`     | Lists and sharing | Number of solutions to `N` queens, building partial solutions as lists that share their tails, as in the Koka and Perceus benchmark                      |
| `rbtree`      | In-place reuse    | Number of `True` values after inserting the keys `N-1` down to `0` into a functional red-black tree, as in the Koka and Perceus benchmark                |
| `sqrtsum`     | Float functions   | Rounded sum of the square roots of `Float.from_int` of the `N` integers from `-N/2`, plus the count of those roots `Float.is_nan` finds                  |
| `tailcalls`   | Tail calls        | Sum of three loops of `N` tail calls each: a function calling itself, two functions calling each other, and a call through a function value              |
| `textbuild`   | Text building     | Sum of the numbers parsed back from 100 short texts per round, plus 1 per round where a line built with `++` equals the same line built by interpolation |

`jsonencode` is not part of the suite: it has no C version and no `size`, so `run.sh` and `bench.t` skip it. It is a package that requires `packages/json` and prints how long `Json.encode` takes on a string of `LENGTH` bytes and on the same string inside 512 nested arrays, which should be about the same:

```sh
_build/default/bin/main.exe build bench/jsonencode/main.sari -o jsonencode
./jsonencode 4000000
_build/default/bin/main.exe run bench/jsonencode/main.sari 100000
```

`textbuild` cannot check the length of what it builds, since `Text` has no length function yet.

## Compile time

`bench/compile/` measures how long the compiler takes to check and build a package, and how long the language server takes to refresh after an edit. After `dune build`, from the repository root:

```sh
sh bench/compile/run.sh
```

`bench/compile/generate.sh DIR [MODULES [LINES]]` writes a package to `DIR/package`: `MODULES` modules `Lib/M1` to `Lib/MN` (50 by default) of about `LINES` lines each (200 by default), a module `Shared` of the same size that every one of them uses, and a `main` that uses them all. Each `Lib/Mi` also uses its parent `Lib/M(i/2)`, so the modules form a binary tree, and those above `N/2`, such as `Lib/MN`, are leaves that only `main` uses. It also writes a single file, `DIR/single.sari`, of about `LINES` lines. Every file is in the canonical layout.

The runner generates the package in a temporary directory and runs `sari` with `SARI_TIMINGS=1`. Each row gives the total wall time and each phase in seconds, the peak heap of `sari` in MiB and the number of programs loaded. The `kib` column gives the peak resident set size in KiB reported by `/usr/bin/time` (`-l` on macOS or `-v` with GNU time), or `-` when unavailable.

For builds, `jobs` counts C compiler jobs (currently one). The driver compiles and links in one call, so `cc` covers both. The runner records the sizes of the emitted C (`c_bytes`) and the executable (`exe_bytes`) in bytes. After timing each build it runs the executable and records the CRC that `cksum` computes over standard output, including the final newline. All columns come from the fastest run of each case.

- `check-cold`: the first `sari check` of the package after it was written, one run.
- `check`: `sari check` again, the best of 3 runs.
- `check-leaf` and `check-shared`: `sari check` after adding a function to the leaf `Lib/MN` or to `Shared`, the best of 3 edits.
- `build`: `sari build --emit-c` of the package's `main`, the best of 3 runs.
- `single-check` and `single-build`: the same for the single file.

Then it runs 3 sessions of `sari lsp`, driven by `test/lsp/lsp_frame.exe`, which open `main.sari`, `Shared.sari`, `Lib/M1.sari`, `Lib/M(N-1).sari` and `Lib/MN.sari` one after another, then change `Lib/MN.sari` and then `Shared.sari`. For each of these events it records how many open documents the server checked again and how long the refresh took, the best of the 3 sessions.

It writes `bench/results/compile/COMMIT.txt`, named and headed like the results of the runtime suite, and compares it with the results of the most recent earlier commit in that directory: for each case the new time, memory and C size divided by the old, and for each LSP event the time divided by the old and the documents rechecked before and after. To compare a change with its parent, run the command on the parent, then on the change.

The options are:

- `--results DIR` writes and compares results in `DIR` instead of `bench/results/compile/`.
- `--modules N` and `--lines N` change the size of the package and the files.

`SARI` names the compiler and `LSP_FRAME` the session driver. They default to `_build/default/bin/main.exe` and `_build/default/test/lsp/lsp_frame.exe`.

`compile.t` runs `sari check`, `sari fmt --check` and `sari run` on both generated inputs. It also checks the timing phases, build results and comparison with older files.

## Split builds

`sari build --jobs N` writes the program as several C units, compiles up to `N` of them at once with the same `CC` and flags, and links the objects. The units are `runtime.h`, which every other unit includes, `owner.c`, which holds the runtime's state, and at most `N` units of generated code. A unit keeps whole recursive groups and each closure with its code. It also keeps a loop with the short functions it calls, and a function with its only caller, as long as the group stays within a unit's share of the emitted C, or 32 KiB when the share is smaller. The units fill in program order, each up to an equal share of the emitted C. With `--emit-c`, `sari build` also keeps the units in `OUT.units`, next to the one-file `OUT.c`.

With `SARI_TIMINGS=1`, each unit's compile and the link print a `timing cc` line as they finish, and the `cc` total is the wall time of all of them:

```sh
sari=$PWD/_build/default/bin/main.exe
sh bench/compile/generate.sh /tmp/gen 50 200
cd /tmp/gen/package && SARI_TIMINGS=1 "$sari" build --jobs 4 main.sari -o demo
```

`sh bench/compile/run.sh --jobs N` builds the package and the single file with `--jobs N` and reports `N` in the `jobs` column, and `sh bench/run.sh --jobs N --no-interp --results DIR` measures the run time of split programs.
