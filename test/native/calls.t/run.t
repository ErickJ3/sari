A function that never returns a pending tail call is called directly, also
in tail position: `quadruple` calls `double` without `vx_run` and without
the trampoline. `double` borrows its argument, so `quadruple` drops it once
the call returns.

  $ voxi build --emit-c calls.voxi -o calls && ./calls
  12 2 True
  $ sed -n '/^static V g2_calls_quadruple(V v[0-9]*) {/,/^}/p' calls.c
  static V g2_calls_quadruple(V v11) {
    V v12;
    VX_CHECK_STACK();
  top:
    v12 = g1_calls_double(v11);
    {
    V r = g1_calls_double(v12);
    vx_drop(v12);
    return r;
    }
  }

`main` calls `quadruple` directly. `apply double 1` passes a known
function, so `apply` is inlined and calls `double`, inlined too: no call is
left. `even` may return a pending call, so its call still goes through
`vx_run`.

  $ sed -n '/^static V g6_calls_main(V v[0-9]*, V v[0-9]*) {/,/^}/p' calls.c | grep ' = .*calls_'
    v22 = g2_calls_quadruple(VX_INT_IMM((int64_t)3ULL));
    v27 = vx_run(g3_calls_even(VX_INT_IMM((int64_t)10ULL)));

Mutual tail recursion stays on the trampoline, in constant stack, and so
does a tail call of a function value.

  $ sed -n '/^static V g3_calls_even(V v[0-9]*) {/,/^}/p' calls.c | grep vx_tail
    return vx_tail((V)&g4_calls_odd_clo, 1, (V[]){v42});
  $ sed -n '/^static V g5_calls_apply(V v[0-9]*, V v[0-9]*) {/,/^}/p' calls.c | grep vx_tail
    return vx_tail(v17, 1, (V[]){v18});
