A direct call that passes a static dictionary calls a copy of the function
with that dictionary bound, whose method calls are known calls: `total` for
`Box` calls `size` of `Box` directly, `twice` for `Box` calls `total` for
`Box`, and `largest` for `Int`, whose `a` is `Int`, takes and returns
`int64_t` values, compares with `vx_int64_gt` and keeps its loop.
`report` keeps its `Console` handler as a parameter, and `matches` the
structural `Eq` dictionary. `total` passed as a
value takes its dictionary, so `apply total` uses the generic `total`; it
passes a known function, so `apply` and then `total` are inlined into `main`.

  $ voxi build --emit-ir specialize.voxi
  fn m1_specialize_Size_specialize_Box_size(v0)
    if v0 is #0
      let v1 = field v0.0 of 1
      return v1
    else
      unreachable
  
  fn g2_specialize_total(v0, v1) -> int64
    let v2 = member v0.0
    let v3 = call v2(v1)
    let v4 = member v0.0
    let v5 = call v4(v1)
    let v6 = unboxed vx_int(v3)
    let v7 = unboxed vx_int(v5)
    let v8 = unboxed vx_int64_add(v6, v7)
    return v8
  
  fn g3_specialize_twice(v0, v1) -> int64
    let v2 = g2_specialize_total(v0, v1)
    let v3 = g2_specialize_total(v0, v1)
    let v4 = unboxed vx_int64_add(v2, v3)
    return v4
  
  fn g4_specialize_largest(v0, v1, v2, int64 v3)
    let v4 = prim vx_int64_equal(v3, (int64_t)0ULL) borrows
    if v4 is #1
      return v1
    else
      join v5 =
        let v6 = member v0.0
        let v7 = call v6(v2, v1)
        let v8 = prim vx_sign_gt(v7) borrows
        if v8 is #1
          jump v2
        else
          jump v1
      let v9 = unboxed vx_int64_sub(v3, (int64_t)1ULL)
      loop(v0, v5, v2, v9)
  
  fn g5_specialize_matches(v0, v1, v2, v3)
    let v4 = prim vx_equal(v2, v3) borrows
    if v4 is #1
      let v5 = member v1.0
      tail call v5(v2)
    else
      return VX_INT_IMM((int64_t)0ULL)
  
  fn g6_specialize_report(v0, v1, v2)
    let v3 = member v1.0
    let v4 = g2_specialize_total(v0, v2)
    let v5 = prim vx_mkint(v4) borrows
    let v6 = prim vx_show_int(v5) borrows
    tail call v3(v6)
  
  fn g7_specialize_apply(v0)
    let v1 = alloc #0(VX_INT_IMM((int64_t)5ULL))
    tail call v0(v1)
  
  fn s57_specialize_total_specialize_Box(v0) -> int64
    let v1 = m1_specialize_Size_specialize_Box_size(v0)
    let v2 = m1_specialize_Size_specialize_Box_size(v0)
    let v3 = unboxed vx_int(v1)
    let v4 = unboxed vx_int(v2)
    let v5 = unboxed vx_int64_add(v3, v4)
    return v5
  
  fn s53_specialize_report_specialize_Box(v0, v1)
    let v2 = member v0.0
    let v3 = s57_specialize_total_specialize_Box(v1)
    let v4 = prim vx_mkint(v3) borrows
    let v5 = prim vx_show_int(v4) borrows
    tail call v2(v5)
  
  fn s67_specialize_twice_specialize_Box(v0) -> int64
    let v1 = s57_specialize_total_specialize_Box(v0)
    let v2 = s57_specialize_total_specialize_Box(v0)
    let v3 = unboxed vx_int64_add(v1, v2)
    return v3
  
  fn s77_specialize_largest_Prelude_Int(int64 v0, int64 v1, int64 v2) -> int64
    let v3 = prim vx_int64_equal(v2, (int64_t)0ULL) borrows
    if v3 is #1
      return v0
    else
      join v4 =
        let v5 = prim vx_int64_gt(v1, v0) borrows
        if v5 is #1
          let v6 = prim vx_mkint(v1) borrows
          jump v6
        else
          let v7 = prim vx_mkint(v0) borrows
          jump v7
      let v8 = unboxed vx_int64_sub(v2, (int64_t)1ULL)
      let v9 = unboxed vx_int(v4)
      loop(v9, v1, v8)
  
  fn s92_specialize_matches_specialize_Box(v0, v1, v2)
    let v3 = prim vx_equal(v1, v2) borrows
    if v3 is #1
      tail m1_specialize_Size_specialize_Box_size(v1)
    else
      return VX_INT_IMM((int64_t)0ULL)
  
  fn g8_specialize_main(v0, v1)
    let v2 = alloc #0(VX_INT_IMM((int64_t)1ULL))
    let v3 = s53_specialize_report_specialize_Box(v0, v2)
    let v4 = member v0.0
    let v5 = alloc #0(VX_INT_IMM((int64_t)2ULL))
    let v6 = s67_specialize_twice_specialize_Box(v5)
    let v7 = prim vx_mkint(v6) borrows
    let v8 = prim vx_show_int(v7) borrows
    let v9 = s77_specialize_largest_Prelude_Int((int64_t)3ULL, (int64_t)9ULL, (int64_t)2ULL)
    let v10 = prim vx_mkint(v9) borrows
    let v11 = prim vx_show_int(v10) borrows
    let v12 = alloc #0(VX_INT_IMM((int64_t)5ULL))
    let v13 = (V)&object51_dictionary_specialize_Size_specialize_Box
    let v14 = member v13.0
    let v15 = call v14(v12)
    let v16 = member v13.0
    let v17 = call v16(v12)
    let v18 = unboxed vx_int(v15)
    let v19 = unboxed vx_int(v17)
    let v20 = unboxed vx_int64_add(v18, v19)
    let v21 = prim vx_mkint(v20) borrows
    let v22 = prim vx_show_int(v21) borrows
    let v23 = alloc #0(VX_INT_IMM((int64_t)6ULL))
    let v24 = alloc #0(VX_INT_IMM((int64_t)6ULL))
    let v25 = s92_specialize_matches_specialize_Box((V)&vx_eq_dictionary, v23, v24)
    let v26 = prim vx_show_int(v25) borrows
    let v27 = prim vx_concat(v8, (V)&text74_, v11, (V)&text74_, v22, (V)&text74_, v26) borrows array
    tail call v4(v27)
  
  fn vx_program(v0)
    tail g8_specialize_main((V)&object106_handler_Console_Console, v0)
  $ voxi build specialize.voxi -o specialize && ./specialize
  2
  8 9 10 6

A function gets at most 8 copies; the ninth instance calls the generic one.

  $ voxi build --emit-ir limit.voxi | grep 'total('
  fn g10_limit_total(v0, v1) -> int64
    let v36 = g10_limit_total((V)&object124_dictionary_limit_Size_limit_T9, v35)
  $ voxi build limit.voxi -o limit && ./limit
  2 4 6 8 10 12 14 16 18
