# Benchmarks

Each benchmark lives in its own directory, `bench/NAME/`:

- `NAME.voxi` and `NAME.c`, both written by hand, run the same algorithm.
- Both take the problem size in decimal as their only argument, print the same checksum on one line of stdout and exit 0.
- `size` holds the default size, at which the native Voxi build ran in about one second when the benchmark was added.
- `test-size` holds a small size for the tests.

The C version is plain C11 with only the standard library, built with `cc -O2`. It is idiomatic C without micro-optimizations, and it allocates where the algorithm allocates.

At the test size, `bench.t` runs each benchmark built with `voxi build`, under `voxi run` and in C, and checks that the three checksums agree.

| Benchmark     | Measures       | Checksum                                                                                                                                          |
| ------------- | -------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| `binarytrees` | Allocation     | Node count over every tree in the classic benchmark: bottom-up trees, a stretch tree, a long-lived tree and many short-lived ones                 |
| `closures`    | Closures       | Running total after `N` steps, each building a partial application and a lambda, composing them into a closure that captures both, and calling it |
| `dispatch`    | Class dispatch | Running total after `N` rounds of calling two class methods, through a polymorphic function, on a square, a rectangle and a circle                |
| `rbtree`      | In-place reuse | Number of `True` values after inserting the keys `N-1` down to `0` into a functional red-black tree, as in the Koka and Perceus benchmark         |
| `tailcalls`   | Tail calls     | Sum of three loops of `N` tail calls each: a function calling itself, two functions calling each other, and a call through a function value       |
