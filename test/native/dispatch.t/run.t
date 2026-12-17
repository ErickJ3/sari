A method of a known instance is called directly, a default method too: the
body of `double` for `Box` calls `size` of `Box` without `member`. `total`
takes its dictionary as a parameter and reads its methods from it; `main`
passes it the dictionary of `Box`, so it calls a copy of `total` for `Box`.

  $ voxi build --emit-ir dispatch.voxi
  fn m1_dispatch_Size_dispatch_Box_size(v0)
    if v0 is #0
      let v1 = field v0.0 of 1
      return v1
    else
      unreachable
  
  fn m2_dispatch_Size_dispatch_Box_double(v0)
    let v1 = m1_dispatch_Size_dispatch_Box_size(v0)
    let v2 = unboxed vx_int(v1)
    let v3 = unboxed vx_int64_mul((int64_t)2ULL, v2)
    let v4 = prim vx_mkint(v3) borrows
    return v4
  
  fn g3_dispatch_total(v0, v1)
    let v2 = member v0.0
    let v3 = call v2(v1)
    let v4 = member v0.1
    let v5 = call v4(v1)
    let v6 = unboxed vx_int(v3)
    let v7 = unboxed vx_int(v5)
    let v8 = unboxed vx_int64_add(v6, v7)
    let v9 = prim vx_mkint(v8) borrows
    return v9
  
  fn s31_dispatch_total_dispatch_Box(v0)
    let v1 = m1_dispatch_Size_dispatch_Box_size(v0)
    let v2 = m2_dispatch_Size_dispatch_Box_double(v0)
    let v3 = unboxed vx_int(v1)
    let v4 = unboxed vx_int(v2)
    let v5 = unboxed vx_int64_add(v3, v4)
    let v6 = prim vx_mkint(v5) borrows
    return v6
  
  fn g4_dispatch_main(v0, v1)
    let v2 = member v0.0
    let v3 = alloc #0(VX_INT_IMM((int64_t)3ULL))
    let v4 = m1_dispatch_Size_dispatch_Box_size(v3)
    let v5 = prim vx_show_int(v4) borrows
    let v6 = alloc #0(VX_INT_IMM((int64_t)4ULL))
    let v7 = m2_dispatch_Size_dispatch_Box_double(v6)
    let v8 = prim vx_show_int(v7) borrows
    let v9 = alloc #0(VX_INT_IMM((int64_t)5ULL))
    let v10 = s31_dispatch_total_dispatch_Box(v9)
    let v11 = prim vx_show_int(v10) borrows
    let v12 = prim vx_concat(v5, (V)&text26_, v8, (V)&text26_, v11) borrows array
    tail call v2(v12)
  
  fn vx_program(v0)
    tail g4_dispatch_main((V)&object45_handler_Console_Console, v0)
  $ voxi build dispatch.voxi -o dispatch && ./dispatch
  3 8 15
