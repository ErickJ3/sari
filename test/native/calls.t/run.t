A function that never returns a pending tail call is called directly, also
in tail position: `quadruple` calls `double` without `vx_run` and without
the trampoline. Both take and return their `Int` as an `int64_t`.

  $ voxi build --emit-c calls.voxi -o calls && ./calls
  12 2 True
  $ sed -n '/^static int64_t g2_calls_quadruple(int64_t v[0-9]*) {/,/^}/p' calls.c
  static int64_t g2_calls_quadruple(int64_t v11) {
    int64_t v12;
    VX_CHECK_STACK();
  top:
    v12 = g1_calls_double(v11);
    VX_OPAQUE_INT64(v12);
    return g1_calls_double(v12);
  }

`main` calls `quadruple` directly. `apply double 1` passes a known
function, so `apply` is inlined and calls `double`, inlined too: no call is
left. `even` may return a pending call, so its call still goes through
`vx_run`.

  $ sed -n '/^static V g6_calls_main(V v[0-9]*, V v[0-9]*) {/,/^}/p' calls.c | grep ' = .*calls_'
    v22 = g2_calls_quadruple((int64_t)3ULL);
    v27 = vx_run(g3_calls_even((int64_t)10ULL));

Mutual tail recursion stays on the trampoline, in constant stack, and so
does a tail call of a function value.

  $ sed -n '/^static V g3_calls_even(int64_t v[0-9]*) {/,/^}/p' calls.c | grep vx_tail
    return vx_tail((V)&g4_calls_odd_clo, 1, (V[]){v39});
  $ sed -n '/^static V g5_calls_apply(V v[0-9]*, int64_t v[0-9]*) {/,/^}/p' calls.c | grep vx_tail
    return vx_tail(v17, 1, (V[]){v41});
