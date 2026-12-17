`voxi build --emit-rc` prints the same functions as `--emit-ir`, after
`Perceus` has added the reference counting, then stops. `dup v` adds an
owner to `v`, `drop v` removes one; a `field` or `captured` read takes its
own reference. `reuse v` turns a cell whose owner is about to let it go into
a token, and `alloc ... reusing` fills that token instead of allocating.

A value used twice is duplicated once.

  $ voxi build --emit-rc twice.voxi
  fn g1_twice_twice(v0)
    dup v0
    let v1 = alloc #0(v0, v0)
    return v1
  
  fn g2_twice_main(v0)
    drop v0
    return VX_UNIT
  
  fn vx_program(v0)
    tail (V)&g2_twice_main_clo(v0)

A value is dropped where it is used for the last time, in each branch.

  $ voxi build --emit-rc last.voxi
  fn g1_last_size(v0)
    if v0 is nil
      drop v0
      return VX_INT_IMM((int64_t)0ULL)
    else
      drop v0
      return VX_INT_IMM((int64_t)1ULL)
  
  fn g2_last_main(v0)
    drop v0
    return VX_UNIT
  
  fn vx_program(v0)
    tail (V)&g2_last_main_clo(v0)

A parameter passed on to another function moves there: no dup, no drop.

  $ voxi build --emit-rc pass.voxi
  fn g1_pass_size(v0)
    if v0 is nil
      drop v0
      return VX_INT_IMM((int64_t)0ULL)
    else
      drop v0
      return VX_INT_IMM((int64_t)1ULL)
  
  fn g2_pass_measure(v0)
    tail (V)&g1_pass_size_clo(v0)
  
  fn g3_pass_main(v0)
    drop v0
    return VX_UNIT
  
  fn vx_program(v0)
    tail (V)&g3_pass_main_clo(v0)

A `when` that builds a cell of the same size as the one it took apart reuses
it.

  $ voxi build --emit-rc reuse.voxi
  fn g1_reuse_grow(v0)
    if v0 is #0
      let v1 = field v0.0 of 1
      let v2 = reuse v0
      let v3 = prim vx_int_add(v1, VX_INT_IMM((int64_t)1ULL)) borrows
      drop v1
      let v4 = alloc #0(v3) reusing v2
      return v4
    else
      if v0 is #1
        let v5 = field v0.0 of 1
        let v6 = reuse v0
        let v7 = prim vx_int_add(v5, VX_INT_IMM((int64_t)1ULL)) borrows
        drop v5
        let v8 = alloc #1(v7) reusing v6
        return v8
      else
        drop v0
        unreachable
  
  fn g2_reuse_main(v0)
    drop v0
    return VX_UNIT
  
  fn vx_program(v0)
    tail (V)&g2_reuse_main_clo(v0)

A closure owns what it captures; its code drops the closure once it has read
the captured values.

  $ voxi build --emit-rc capture.voxi
  code fn6_lambda(v0, v1)
    drop v1
    let v2 = captured v0.0
    drop v0
    return v2
  
  fn g1_capture_always(v0)
    let v1 = closure fn6_lambda/1 [v0]
    return v1
  
  fn g2_capture_main(v0)
    drop v0
    return VX_UNIT
  
  fn vx_program(v0)
    tail (V)&g2_capture_main_clo(v0)

An early return through `try` drops what the rest of the function would
have used.

  $ voxi build --emit-rc early.voxi
  fn g1_early_pair(v0, v1)
    if v1 is #1
      let v2 = field v1.0 of 1
      let v3 = reuse v1
      let v4 = alloc #0(v0, v2)
      let v5 = alloc #1(v4) reusing v3
      return v5
    else
      drop v0
      return v1
  
  fn g2_early_main(v0)
    drop v0
    return VX_UNIT
  
  fn vx_program(v0)
    tail (V)&g2_early_main_clo(v0)

Nothing is written next to the files.

  $ ls
  capture.voxi
  early.voxi
  last.voxi
  pass.voxi
  reuse.voxi
  twice.voxi
