A call of a function value whose function is known, or a call that passes
one, runs a copy of the function's body when the function is small and
cannot reach itself. In `step`, `composed total` calls `compose` with all
its arguments, `compose` calls the lambda `scale` and the partial
application `add i`, and each is inlined in turn: no closure and no partial
application is built, and `step` is plain arithmetic. `repeat` calls
itself, so `main` calls it and builds `add 1` for it. `jump` passes itself
to `hop`, which is inlined: its call of `next` becomes a tail call of
`jump` itself, which loops on its `int64_t` parameters. Inlining runs before
`Unbox`, so a copied body and a loop it creates take the unboxed conventions
of the function they land in.

  $ sari build --emit-ir inline.sari | sed -n '/^fn g3_inline_step/,/^$/p;/^fn g[0-9]*_inline_jump/,/^$/p;/^fn g[0-9]*_inline_main/,/^$/p'
  fn g3_inline_step(int64 v0, int64 v1) -> int64
    let v2 = unboxed sr_int64_mul(v1, (int64_t)3ULL)
    let v3 = unboxed sr_int64_add(v2, v0)
    let v4 = unboxed sr_int64_add(v0, v3)
    return v4
  
  fn g6_inline_jump(int64 v0, int64 v1) -> int64
    if v0 is 0
      return v1
    else
      let v2 = unboxed sr_int64_sub(v0, (int64_t)1ULL)
      let v3 = unboxed sr_int64_add(v1, v0)
      loop(v2, v3)
  
  fn g7_inline_main(v0, v1)
    let v2 = member v0.0
    let v3 = g3_inline_step((int64_t)2ULL, (int64_t)5ULL)
    let v4 = prim sr_mkint(v3) borrows
    let v5 = prim sr_show_int(v4) borrows
    let v6 = call (V)&g1_inline_add_clo(SR_INT_IMM((int64_t)1ULL))
    let v7 = g4_inline_repeat(v6, (int64_t)3ULL, (int64_t)0ULL)
    let v8 = prim sr_mkint(v7) borrows
    let v9 = prim sr_show_int(v8) borrows
    let v10 = g6_inline_jump((int64_t)4ULL, (int64_t)0ULL)
    let v11 = prim sr_mkint(v10) borrows
    let v12 = prim sr_show_int(v11) borrows
    let v13 = prim sr_concat(v5, (V)&text45_, v9, (V)&text45_, v12) borrows array
    tail call v2(v13)
  
  $ sari build --debug inline.sari -o inline && SARI_RC_STATS=1 ./inline
  19 3 10
  sari: 5 allocated, 0 reused, 3 dups, 8 drops
