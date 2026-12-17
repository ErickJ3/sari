# Benchmarks

Each benchmark lives in its own directory, `bench/NAME/`:

- `NAME.voxi` and `NAME.c`, both written by hand, run the same algorithm.
- Both take the problem size in decimal as their only argument, print the same checksum on one line of stdout and exit 0.
- `size` holds the default size, at which the native Voxi build ran in about one second when the benchmark was added.
- `test-size` holds a small size for the tests.

The C version is plain C11 with only the standard library, built with `cc -O2`. It is idiomatic C without micro-optimizations, and it allocates where the algorithm allocates.

At the test size, `bench.t` runs each benchmark built with `voxi build`, under `voxi run` and in C, and checks that the three checksums agree.

| Benchmark     | Measures          | Checksum                                                                                                                                                 |
| ------------- | ----------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `binarytrees` | Allocation        | Node count over every tree in the classic benchmark: bottom-up trees, a stretch tree, a long-lived tree and many short-lived ones                        |
| `cfold`       | Tree rebuilding   | Node count after reassociating and constant folding the Koka and Perceus expression tree of depth 16, summed over `N` runs                               |
| `closures`    | Closures          | Running total after `N` steps, each building a partial application and a lambda, composing them into a closure that captures both, and calling it        |
| `deriv`       | Tree rebuilding   | Node count of the `N`th derivative of `x^x`, simplified as in the Koka and Perceus benchmark                                                             |
| `dispatch`    | Class dispatch    | Running total after `N` rounds of calling two class methods, through a polymorphic function, on a square, a rectangle and a circle                       |
| `floatmath`   | Float arithmetic  | Sum of the Mandelbrot escape counts, at most 50 each, over an `N` by `N` grid of the rectangle from -2-1.25i to 0.5+1.25i                                |
| `intmath`     | Int arithmetic    | Hash, wrapping like `Int`, of `N` steps of a 64-bit LCG, each mixing in a quotient of the state and the Collatz step count of its remainder              |
| `nqueens`     | Lists and sharing | Number of solutions to `N` queens, building partial solutions as lists that share their tails, as in the Koka and Perceus benchmark                      |
| `rbtree`      | In-place reuse    | Number of `True` values after inserting the keys `N-1` down to `0` into a functional red-black tree, as in the Koka and Perceus benchmark                |
| `tailcalls`   | Tail calls        | Sum of three loops of `N` tail calls each: a function calling itself, two functions calling each other, and a call through a function value              |
| `textbuild`   | Text building     | Sum of the numbers parsed back from 100 short texts per round, plus 1 per round where a line built with `++` equals the same line built by interpolation |

`textbuild` cannot check the length of what it builds, since `Text` has no length function yet.
