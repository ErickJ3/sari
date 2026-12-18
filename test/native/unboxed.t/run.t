A top-level function takes its `Int` and `Float` parameters as C `int64_t`
and `double` values, and returns a scalar result as one too when it never
returns a pending tail call and is never a function value. `fib` takes and
returns an `int64_t`; `inc` is a function value (`times inc 3 0`, which
is recursive and so not inlined), so it returns a boxed `Int`; `ping` and `pong` call each other through the
trampoline, which passes boxed values, so they return boxed values too.

  $ sari build --emit-ir unboxed.sari | grep '^fn'
  fn g1_unboxed_fib(int64 v0) -> int64
  fn g2_unboxed_inc(int64 v0)
  fn g3_unboxed_times(v0, int64 v1, int64 v2) -> int64
  fn g4_unboxed_ping(int64 v0)
  fn g5_unboxed_pong(int64 v0)
  fn g6_unboxed_same(double v0, double v1)
  fn g7_unboxed_main(v0, v1)
  fn sr_program(v0)

The recursive calls of `fib` pass and return `int64_t` values with no box.
The result of a call goes through `SR_OPAQUE_INT64`, which keeps the C
compiler from turning the recursion into a loop that would never reach the
stack check.

  $ sari build --emit-c unboxed.sari -o unboxed && ./unboxed
  6765 3 0 True
  $ sed -n '/^static int64_t g1_unboxed_fib(int64_t v[0-9]*) {/,/^}/p' unboxed.c
  static int64_t g1_unboxed_fib(int64_t v10) {
    int64_t v15, v14, v13, v12, v11;
    SR_CHECK_STACK();
  top:
    if (v10 == (int64_t)0ULL) {
    return (int64_t)0ULL;
    } else {
    if (v10 == (int64_t)1ULL) {
    return (int64_t)1ULL;
    } else {
    v11 = sr_int64_sub(v10, (int64_t)1ULL);
    v12 = g1_unboxed_fib(v11);
    SR_OPAQUE_INT64(v12);
    v13 = sr_int64_sub(v10, (int64_t)2ULL);
    v14 = g1_unboxed_fib(v13);
    SR_OPAQUE_INT64(v14);
    v15 = sr_int64_add(v12, v14);
    return v15;
    }
    }
  }

The code of the static closure, for calls through a closure or the
trampoline, reads and drops the boxed argument, then boxes the result. That
of `inc` ends in a C tail call.

  $ sed -n '/^static V g1_unboxed_fib_code(V self, V \*a) {/,/^}/p' unboxed.c
  static V g1_unboxed_fib_code(V self, V *a) {
    (void)self;
    (void)a;
    int64_t u0 = sr_int(a[0]);
    sr_drop(a[0]);
    return sr_mkint(g1_unboxed_fib(u0));
  }
  $ sed -n '/^static V g2_unboxed_inc_code(V self, V \*a) {/,/^}/p' unboxed.c
  static V g2_unboxed_inc_code(V self, V *a) {
    (void)self;
    (void)a;
    int64_t u0 = sr_int(a[0]);
    sr_drop(a[0]);
    return g2_unboxed_inc(u0);
  }

`main` passes the literal unboxed and boxes the result to show it.

  $ sed -n '/^static V g[0-9]*_unboxed_main(V v[0-9]*, V v[0-9]*) {/,/^}/p' unboxed.c | grep -A2 'unboxed_fib('
    v32 = g1_unboxed_fib((int64_t)20ULL);
    SR_OPAQUE_INT64(v32);
    v55 = sr_mkint(v32);

The trampoline gets boxed arguments.

  $ sed -n '/^static V g[0-9]*_unboxed_ping(int64_t v[0-9]*) {/,/^}/p' unboxed.c | grep -B1 sr_tail
    v53 = sr_mkint(v24);
    return sr_tail((V)&g5_unboxed_pong_clo, 1, (V[]){v53});

`==` and `!=` on `Float` compare the doubles, as structural equality does
(IEEE: NaN differs from itself, -0.0 equals 0.0).

  $ sari build --emit-ir unboxed.sari | sed -n '/^fn g[0-9]*_unboxed_same/,/^$/p'
  fn g6_unboxed_same(double v0, double v1)
    let v2 = prim sr_double_equal(v0, v1) borrows
    return v2
  
