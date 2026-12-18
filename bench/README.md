# Benchmarks

Each benchmark lives in its own directory, `bench/NAME/`:

- `NAME.voxi` and `NAME.c`, both written by hand, run the same algorithm.
- Both take the problem size in decimal as their only argument, print the same checksum on one line of stdout and exit 0.
- `size` holds the default size, at which the native Voxi build ran in about one second when the benchmark was added.
- `test-size` holds a small size for the tests.

The C version is plain C11 with only the standard library, built with `cc -O2`. It is idiomatic C without micro-optimizations, and it allocates where the algorithm allocates.

At the test size, `bench.t` runs each benchmark built with `voxi build`, under `voxi run` and in C, and checks that the three checksums agree.

## Running

After `dune build`, from the repository root:

```sh
sh bench/run.sh
```

For each benchmark, the runner builds the Voxi program with `voxi build` and with `voxi build --debug`, and the C program with `cc -O2`. It runs the native build, the interpreter (`voxi run`) and the C program at the size in `size`, and stops if their checksums differ. A full run takes about 10 minutes on an M1 Pro, mostly in the interpreter.

It writes `bench/results/COMMIT.txt`, where `COMMIT` is the short hash of the checked-out commit, with the machine, OS, C compiler and date at the top. For each benchmark and implementation, the file has the best wall time of 3 runs in seconds and the smallest peak resident set size of the 3 runs in KiB, both measured with `/usr/bin/time` (`-l` on macOS, `-v` on Linux). Below that come the counts that `VOXI_RC_STATS=1` makes the `--debug` build print: objects allocated, cells reused, dups and drops. The `--debug` build runs at the test size, because it never frees memory and would run out of it at the full size.

The runner then compares the file with the results of the most recent earlier commit in `bench/results/` and prints, for each benchmark and implementation, the new time and memory divided by the old.

The options are:

- `--results DIR` writes and compares results in `DIR` instead of `bench/results/`.
- `--test-size` runs each benchmark at its test size.
- `--sanitize` builds each benchmark at its test size with `CC` set to AddressSanitizer and UndefinedBehaviorSanitizer, the flags of `dune build @sanitize`. It runs the native build, the `--debug` build and the C program, fails on any sanitizer report, and writes no results.
- `--no-interp` skips building and running the interpreter and leaves its rows out of the results, which still check that the native build and the C program print the same checksum; a comparison with a file that has interpreter rows lists only the rows both have.
- Names after the options, such as `sh bench/run.sh rbtree deriv`, run only those benchmarks.

`VOXI` names the compiler. It defaults to `_build/default/bin/main.exe`.

`run.t` runs the runner on `nqueens` at its test size with a stand-in `git`, and checks the results file and the comparison table.

| Benchmark     | Measures          | Checksum                                                                                                                                                 |
| ------------- | ----------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `binarytrees` | Allocation        | Node count over every tree in the classic benchmark: bottom-up trees, a stretch tree, a long-lived tree and many short-lived ones                        |
| `cfold`       | Tree rebuilding   | Node count after reassociating and constant folding the Koka and Perceus expression tree of depth 16, summed over `N` runs                               |
| `closures`    | Closures          | Running total after `N` steps, each building a partial application and a lambda, composing them into a closure that captures both, and calling it        |
| `deriv`       | Tree rebuilding   | Node count of the `N`th derivative of `x^x`, simplified as in the Koka and Perceus benchmark                                                             |
| `dispatch`    | Class dispatch    | Running total after `N` rounds of calling two class methods, through a polymorphic function, on a square, a rectangle and a circle                       |
| `fib`         | Non-tail calls    | Naive doubly recursive Fibonacci of `N` on `Int`, with no memoization                                                                                    |
| `floatmath`   | Float arithmetic  | Sum of the Mandelbrot escape counts, at most 50 each, over an `N` by `N` grid of the rectangle from -2-1.25i to 0.5+1.25i                                |
| `intmath`     | Int arithmetic    | Hash, wrapping like `Int`, of `N` steps of a 64-bit LCG, each mixing in a quotient of the state and the Collatz step count of its remainder              |
| `nqueens`     | Lists and sharing | Number of solutions to `N` queens, building partial solutions as lists that share their tails, as in the Koka and Perceus benchmark                      |
| `rbtree`      | In-place reuse    | Number of `True` values after inserting the keys `N-1` down to `0` into a functional red-black tree, as in the Koka and Perceus benchmark                |
| `tailcalls`   | Tail calls        | Sum of three loops of `N` tail calls each: a function calling itself, two functions calling each other, and a call through a function value              |
| `textbuild`   | Text building     | Sum of the numbers parsed back from 100 short texts per round, plus 1 per round where a line built with `++` equals the same line built by interpolation |

`jsonencode` is not part of the suite: it has no C version and no `size`, so `run.sh` and `bench.t` skip it. It is a package that requires `packages/json` and prints how long `Json.encode` takes on a string of `LENGTH` bytes and on the same string inside 512 nested arrays, which should be about the same:

```sh
_build/default/bin/main.exe build bench/jsonencode/main.voxi -o jsonencode
./jsonencode 4000000
_build/default/bin/main.exe run bench/jsonencode/main.voxi 100000
```

`textbuild` cannot check the length of what it builds, since `Text` has no length function yet.
