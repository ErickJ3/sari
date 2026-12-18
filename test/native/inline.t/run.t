A call of a function value whose function is known, or a call that passes
one, runs a copy of the function's body when the function is small and
cannot reach itself. In `step`, `composed total` calls `compose` with all
its arguments, `compose` calls the lambda `scale` and the partial
application `add i`, and each is inlined in turn: no closure and no partial
application is built, and `step` is plain arithmetic. `repeat` calls
itself, so `main` calls it and builds `add 1` for it. `jump` passes itself
to `hop`, which is inlined: its call of `next` becomes a tail call of
`jump` itself, which loops.

  $ voxi build --emit-ir inline.voxi | sed -n '/^fn g3_inline_step/,/^$/p;/^fn g[0-9]*_inline_jump/,/^$/p;/^fn g[0-9]*_inline_main/,/^$/p'
  fn g3_inline_step(v0, v1)
    let v2 = unboxed vx_int(v1)
    let v3 = unboxed vx_int64_mul(v2, (int64_t)3ULL)
    let v4 = unboxed vx_int(v0)
    let v5 = unboxed vx_int64_add(v3, v4)
    let v6 = unboxed vx_int64_add(v4, v5)
    let v7 = prim vx_mkint(v6) borrows
    return v7
  
  fn g6_inline_jump(v0, v1)
    if v0 is 0
      return v1
    else
      let v2 = unboxed vx_int(v0)
      let v3 = unboxed vx_int64_sub(v2, (int64_t)1ULL)
      let v4 = unboxed vx_int(v1)
      let v5 = unboxed vx_int64_add(v4, v2)
      let v6 = prim vx_mkint(v3) borrows
      let v7 = prim vx_mkint(v5) borrows
      loop(v6, v7)
  
  fn g7_inline_main(v0, v1)
    let v2 = member v0.0
    let v3 = g3_inline_step(VX_INT_IMM((int64_t)2ULL), VX_INT_IMM((int64_t)5ULL))
    let v4 = prim vx_show_int(v3) borrows
    let v5 = call (V)&g1_inline_add_clo(VX_INT_IMM((int64_t)1ULL))
    let v6 = g4_inline_repeat(v5, VX_INT_IMM((int64_t)3ULL), VX_INT_IMM((int64_t)0ULL))
    let v7 = prim vx_show_int(v6) borrows
    let v8 = g6_inline_jump(VX_INT_IMM((int64_t)4ULL), VX_INT_IMM((int64_t)0ULL))
    let v9 = prim vx_show_int(v8) borrows
    let v10 = prim vx_concat(v4, (V)&text45_, v7, (V)&text45_, v9) borrows array
    tail call v2(v10)
  
  $ voxi build --debug inline.voxi -o inline && VOXI_RC_STATS=1 ./inline
  19 3 10
  voxi: 5 allocated, 0 reused, 3 dups, 8 drops
