A direct call that passes a static dictionary calls a copy of the function
with that dictionary bound, whose method calls are known calls: `total` for
`Box` calls `size` of `Box` directly, `twice` for `Box` calls `total` for
`Box`, and `largest` for `Int` compares with `vx_int_gt` and keeps its loop.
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
  
  fn g2_specialize_total(v0, v1)
    let v2 = member v0.0
    let v3 = call v2(v1)
    let v4 = member v0.0
    let v5 = call v4(v1)
    let v6 = unboxed vx_int(v3)
    let v7 = unboxed vx_int(v5)
    let v8 = unboxed vx_int64_add(v6, v7)
    let v9 = prim vx_mkint(v8) borrows
    return v9
  
  fn g3_specialize_twice(v0, v1)
    let v2 = g2_specialize_total(v0, v1)
    let v3 = g2_specialize_total(v0, v1)
    let v4 = unboxed vx_int(v2)
    let v5 = unboxed vx_int(v3)
    let v6 = unboxed vx_int64_add(v4, v5)
    let v7 = prim vx_mkint(v6) borrows
    return v7
  
  fn g4_specialize_largest(v0, v1, v2, v3)
    let v4 = unboxed vx_int(v3)
    let v5 = prim vx_int64_equal(v4, (int64_t)0ULL) borrows
    if v5 is #1
      return v1
    else
      join v6 =
        let v7 = member v0.0
        let v8 = call v7(v2, v1)
        let v9 = prim vx_sign_gt(v8) borrows
        if v9 is #1
          jump v2
        else
          jump v1
      let v10 = unboxed vx_int64_sub(v4, (int64_t)1ULL)
      let v11 = prim vx_mkint(v10) borrows
      loop(v0, v6, v2, v11)
  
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
    let v5 = prim vx_show_int(v4) borrows
    tail call v3(v5)
  
  fn g7_specialize_apply(v0)
    let v1 = alloc #0(VX_INT_IMM((int64_t)5ULL))
    tail call v0(v1)
  
  fn s57_specialize_total_specialize_Box(v0)
    let v1 = m1_specialize_Size_specialize_Box_size(v0)
    let v2 = m1_specialize_Size_specialize_Box_size(v0)
    let v3 = unboxed vx_int(v1)
    let v4 = unboxed vx_int(v2)
    let v5 = unboxed vx_int64_add(v3, v4)
    let v6 = prim vx_mkint(v5) borrows
    return v6
  
  fn s53_specialize_report_specialize_Box(v0, v1)
    let v2 = member v0.0
    let v3 = s57_specialize_total_specialize_Box(v1)
    let v4 = prim vx_show_int(v3) borrows
    tail call v2(v4)
  
  fn s67_specialize_twice_specialize_Box(v0)
    let v1 = s57_specialize_total_specialize_Box(v0)
    let v2 = s57_specialize_total_specialize_Box(v0)
    let v3 = unboxed vx_int(v1)
    let v4 = unboxed vx_int(v2)
    let v5 = unboxed vx_int64_add(v3, v4)
    let v6 = prim vx_mkint(v5) borrows
    return v6
  
  fn s77_specialize_largest_Prelude_Int(v0, v1, v2)
    let v3 = unboxed vx_int(v2)
    let v4 = prim vx_int64_equal(v3, (int64_t)0ULL) borrows
    if v4 is #1
      return v0
    else
      join v5 =
        let v6 = unboxed vx_int(v1)
        let v7 = unboxed vx_int(v0)
        let v8 = prim vx_int64_gt(v6, v7) borrows
        if v8 is #1
          jump v1
        else
          jump v0
      let v9 = unboxed vx_int64_sub(v3, (int64_t)1ULL)
      let v10 = prim vx_mkint(v9) borrows
      loop(v5, v1, v10)
  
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
    let v7 = prim vx_show_int(v6) borrows
    let v8 = s77_specialize_largest_Prelude_Int(VX_INT_IMM((int64_t)3ULL), VX_INT_IMM((int64_t)9ULL), VX_INT_IMM((int64_t)2ULL))
    let v9 = prim vx_show_int(v8) borrows
    let v10 = alloc #0(VX_INT_IMM((int64_t)5ULL))
    let v11 = (V)&object51_dictionary_specialize_Size_specialize_Box
    let v12 = member v11.0
    let v13 = call v12(v10)
    let v14 = member v11.0
    let v15 = call v14(v10)
    let v16 = unboxed vx_int(v13)
    let v17 = unboxed vx_int(v15)
    let v18 = unboxed vx_int64_add(v16, v17)
    let v19 = prim vx_mkint(v18) borrows
    let v20 = prim vx_show_int(v19) borrows
    let v21 = alloc #0(VX_INT_IMM((int64_t)6ULL))
    let v22 = alloc #0(VX_INT_IMM((int64_t)6ULL))
    let v23 = s92_specialize_matches_specialize_Box((V)&vx_eq_dictionary, v21, v22)
    let v24 = prim vx_show_int(v23) borrows
    let v25 = prim vx_concat(v7, (V)&text74_, v9, (V)&text74_, v20, (V)&text74_, v24) borrows array
    tail call v4(v25)
  
  fn vx_program(v0)
    tail g8_specialize_main((V)&object106_handler_Console_Console, v0)
  $ voxi build specialize.voxi -o specialize && ./specialize
  2
  8 9 10 6

A function gets at most 8 copies; the ninth instance calls the generic one.

  $ voxi build --emit-ir limit.voxi | grep 'total('
  fn g10_limit_total(v0, v1)
    let v28 = g10_limit_total((V)&object124_dictionary_limit_Size_limit_T9, v27)
  $ voxi build limit.voxi -o limit && ./limit
  2 4 6 8 10 12 14 16 18
