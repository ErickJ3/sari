`voxi build --emit-ir` prints the functions of the file, and the entry point
`vx_program`, as `Lower` leaves them, then stops: no C file and no
executable. Variables are numbered from `v0` in each function; `#N` is a
constructor tag and `v0.1` the field 1 of `v0`.

A `when` on constructors tests the tag, then reads the fields.

  $ voxi build --emit-ir shape.voxi
  fn g1_shape_area(v0)
    if v0 is #0
      let v1 = field v0.0 of 1
      let v2 = prim vx_int_mul(v1, v1) borrows
      return v2
    else
      if v0 is #1
        let v3 = field v0.0 of 2
        let v4 = field v0.1 of 2
        let v5 = prim vx_int_mul(v3, v4) borrows
        return v5
      else
        unreachable
  
  fn g2_shape_main(v0)
    return VX_UNIT
  
  fn vx_program(v0)
    tail (V)&g2_shape_main_clo(v0)

A lambda is a closure with its captured variables; its code reads them from
the closure, its first parameter.

  $ voxi build --emit-ir closure.voxi
  code fn6_lambda(v0, v1)
    let v2 = captured v0.0
    let v3 = prim vx_int_add(v1, v2) borrows
    return v3
  
  fn g1_closure_adder(v0)
    let v1 = closure fn6_lambda/1 [v0]
    return v1
  
  fn g2_closure_main(v0)
    return VX_UNIT
  
  fn vx_program(v0)
    tail (V)&g2_closure_main_clo(v0)

A record update reads the fields it keeps and allocates a new record.

  $ voxi build --emit-ir update.voxi
  fn g1_update_shift(v0)
    let v1 = field v0.0 of 2
    let v2 = prim vx_int_add(v1, VX_INT_IMM((int64_t)1ULL)) borrows
    let v3 = field v0.1 of 2
    let v4 = alloc #0(v2, v3)
    return v4
  
  fn g2_update_main(v0)
    return VX_UNIT
  
  fn vx_program(v0)
    tail (V)&g2_update_main_clo(v0)

A self tail call is a loop, any other tail call a `tail`.

  $ voxi build --emit-ir tail.voxi
  fn g1_tail_sum(v0, v1)
    let v2 = prim vx_int_equal(v1, VX_INT_IMM((int64_t)0ULL)) borrows
    if v2 is #1
      return v0
    else
      let v3 = prim vx_int_add(v0, v1) borrows
      let v4 = prim vx_int_sub(v1, VX_INT_IMM((int64_t)1ULL)) borrows
      loop(v3, v4)
  
  fn g2_tail_triangle(v0)
    tail (V)&g1_tail_sum_clo(VX_INT_IMM((int64_t)0ULL), v0)
  
  fn g3_tail_main(v0)
    return VX_UNIT
  
  fn vx_program(v0)
    tail (V)&g3_tail_main_clo(v0)

Nothing is written next to the files.

  $ ls
  closure.voxi
  shape.voxi
  tail.voxi
  update.voxi
