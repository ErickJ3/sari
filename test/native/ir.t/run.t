`voxi build --emit-ir` prints the functions of the file, and the entry point
`vx_program`, as `Lower` leaves them, then stops: no C file and no
executable. Variables are numbered from `v0` in each function; `#N` is a
constructor tag and `v0.1` the field 1 of `v0`.

A `when` on constructors tests the tag, then reads the fields.

  $ voxi build --emit-ir shape.voxi
  fn g1_shape_area(v0)
    if v0 is #0
      let v1 = field v0.0 of 1
      let v2 = unboxed vx_int(v1)
      let v3 = unboxed vx_int64_mul(v2, v2)
      let v4 = prim vx_mkint(v3) borrows
      return v4
    else
      if v0 is #1
        let v5 = field v0.0 of 2
        let v6 = field v0.1 of 2
        let v7 = unboxed vx_int(v5)
        let v8 = unboxed vx_int(v6)
        let v9 = unboxed vx_int64_mul(v7, v8)
        let v10 = prim vx_mkint(v9) borrows
        return v10
      else
        unreachable
  
  fn g2_shape_main(v0)
    return VX_UNIT
  
  fn vx_program(v0)
    tail g2_shape_main(v0)

A lambda is a closure with its captured variables; its code reads them from
the closure, its first parameter.

  $ voxi build --emit-ir closure.voxi
  code fn6_lambda(v0, v1)
    let v2 = captured v0.0
    let v3 = unboxed vx_int(v1)
    let v4 = unboxed vx_int(v2)
    let v5 = unboxed vx_int64_add(v3, v4)
    let v6 = prim vx_mkint(v5) borrows
    return v6
  
  fn g1_closure_adder(v0)
    let v1 = closure fn6_lambda/1 [v0]
    return v1
  
  fn g2_closure_main(v0)
    return VX_UNIT
  
  fn vx_program(v0)
    tail g2_closure_main(v0)

A record update reads the fields it keeps and allocates a new record.

  $ voxi build --emit-ir update.voxi
  fn g1_update_shift(v0)
    let v1 = field v0.0 of 2
    let v2 = unboxed vx_int(v1)
    let v3 = unboxed vx_int64_add(v2, (int64_t)1ULL)
    let v4 = field v0.1 of 2
    let v5 = prim vx_mkint(v3) borrows
    let v6 = alloc #0(v5, v4)
    return v6
  
  fn g2_update_main(v0)
    return VX_UNIT
  
  fn vx_program(v0)
    tail g2_update_main(v0)

A self tail call is a loop, any other tail call a `tail`.

  $ voxi build --emit-ir tail.voxi
  fn g1_tail_sum(v0, v1)
    let v2 = unboxed vx_int(v1)
    let v3 = prim vx_int64_equal(v2, (int64_t)0ULL) borrows
    if v3 is #1
      return v0
    else
      let v4 = unboxed vx_int(v0)
      let v5 = unboxed vx_int64_add(v4, v2)
      let v6 = unboxed vx_int64_sub(v2, (int64_t)1ULL)
      let v7 = prim vx_mkint(v5) borrows
      let v8 = prim vx_mkint(v6) borrows
      loop(v7, v8)
  
  fn g2_tail_triangle(v0)
    tail g1_tail_sum(VX_INT_IMM((int64_t)0ULL), v0)
  
  fn g3_tail_main(v0)
    return VX_UNIT
  
  fn vx_program(v0)
    tail g3_tail_main(v0)

Float arithmetic and comparisons work on C doubles: a boxed Float is read
once with `vx_double`, a literal is a C literal, and a result is boxed with
`vx_mkfloat` only where a boxed value is needed, here the returned one.

  $ voxi build --emit-ir float.voxi
  fn g1_float_norm(v0, v1)
    let v2 = unboxed vx_double(v0)
    let v3 = unboxed vx_double_mul(v2, v2)
    let v4 = unboxed vx_double(v1)
    let v5 = unboxed vx_double_mul(v4, v4)
    let v6 = unboxed vx_double_add(v3, v5)
    let v7 = prim vx_double_gt(v6, 0x1p+0) borrows
    if v7 is #1
      let v8 = unboxed vx_double_mul(v2, v2)
      let v9 = prim vx_mkfloat(v8) borrows
      return v9
    else
      let v10 = unboxed vx_double_add(v4, 0x1p-1)
      let v11 = prim vx_mkfloat(v10) borrows
      return v11
  
  fn g2_float_main(v0)
    return VX_UNIT
  
  fn vx_program(v0)
    tail g2_float_main(v0)

In C the doubles are `double` locals.

  $ voxi build --emit-c float.voxi -o norm
  $ sed -n '/^static V g1_float_norm(V v[0-9]*, V v[0-9]*) {/,/^}/p' norm.c
  static V g1_float_norm(V v5, V v6) {
    V v11, v23, v24;
    double v13, v14, v9, v8, v22, v7, v21;
    VX_CHECK_STACK();
  top:
    v21 = vx_double(v5);
    v7 = vx_double_mul(v21, v21);
    v22 = vx_double(v6);
    v8 = vx_double_mul(v22, v22);
    v9 = vx_double_add(v7, v8);
    v11 = vx_double_gt(v9, 0x1p+0);
    if (vx_tag(v11) == 1) {
    vx_drop(v11);
    v14 = vx_double_mul(v21, v21);
    v24 = vx_mkfloat(v14);
    return v24;
    } else {
    vx_drop(v11);
    v13 = vx_double_add(v22, 0x1p-1);
    v23 = vx_mkfloat(v13);
    return v23;
    }
  }
  $ rm norm norm.c

Int arithmetic and comparisons work the same way on C int64_t values: a
boxed Int is read once with `vx_int`, a literal is a C literal, and a result
is boxed with `vx_mkint` only where a boxed value is needed, here the loop
arguments. A pattern on an Int already read tests the int64_t.

  $ voxi build --emit-ir int.voxi
  fn g1_int_steps(v0, v1)
    if v0 is 1
      return v1
    else
      let v2 = unboxed vx_int(v0)
      let v3 = unboxed vx_int64_rem(v2, (int64_t)4ULL)
      if v3 is 0
        let v4 = unboxed vx_int64_div(v2, (int64_t)4ULL)
        let v5 = unboxed vx_int(v1)
        let v6 = unboxed vx_int64_add(v5, (int64_t)1ULL)
        let v7 = prim vx_mkint(v4) borrows
        let v8 = prim vx_mkint(v6) borrows
        loop(v7, v8)
      else
        let v9 = unboxed vx_int64_mul((int64_t)3ULL, v2)
        let v10 = unboxed vx_int64_add(v9, (int64_t)1ULL)
        let v11 = unboxed vx_int(v1)
        let v12 = unboxed vx_int64_add(v11, (int64_t)1ULL)
        let v13 = prim vx_mkint(v10) borrows
        let v14 = prim vx_mkint(v12) borrows
        loop(v13, v14)
  
  fn g2_int_main(v0)
    return VX_UNIT
  
  fn vx_program(v0)
    tail g2_int_main(v0)
  $ voxi build --emit-c int.voxi -o steps
  $ sed -n '/^static V g1_int_steps(V v[0-9]*, V v[0-9]*) {/,/^}/p' steps.c | grep -E '^ *(int64_t|if) '
    int64_t v12, v20, v11, v10, v9, v23, v8, v7, v19;
    if (vx_int(v5) == (int64_t)1ULL) {
    if (v7 == (int64_t)0ULL) {
  $ rm steps steps.c

Nothing is written next to the files.

  $ ls
  closure.voxi
  float.voxi
  int.voxi
  shape.voxi
  tail.voxi
  update.voxi
