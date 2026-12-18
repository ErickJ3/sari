`sari build --emit-ir` prints the functions of the file, and the entry point
`sr_program`, as `Lower` leaves them, then stops: no C file and no
executable. Variables are numbered from `v0` in each function; `#N` is a
constructor tag and `v0.1` the field 1 of `v0`.

A `when` on constructors tests the tag, then reads the fields.

  $ sari build --emit-ir shape.sari
  fn g1_shape_area(v0) -> int64
    if v0 is #0
      let v1 = field v0.0 of 1
      let v2 = unboxed sr_int(v1)
      let v3 = unboxed sr_int64_mul(v2, v2)
      return v3
    else
      if v0 is #1
        let v4 = field v0.0 of 2
        let v5 = field v0.1 of 2
        let v6 = unboxed sr_int(v4)
        let v7 = unboxed sr_int(v5)
        let v8 = unboxed sr_int64_mul(v6, v7)
        return v8
      else
        unreachable
  
  fn g2_shape_main(v0)
    return SR_UNIT
  
  fn sr_program(v0)
    tail g2_shape_main(v0)

A lambda is a closure with its captured variables; its code reads them from
the closure, its first parameter.

  $ sari build --emit-ir closure.sari
  code fn6_lambda(v0, v1)
    let v2 = captured v0.0
    let v3 = unboxed sr_int(v1)
    let v4 = unboxed sr_int(v2)
    let v5 = unboxed sr_int64_add(v3, v4)
    let v6 = prim sr_mkint(v5) borrows
    return v6
  
  fn g1_closure_adder(int64 v0)
    let v1 = prim sr_mkint(v0) borrows
    let v2 = closure fn6_lambda/1 [v1]
    return v2
  
  fn g2_closure_main(v0)
    return SR_UNIT
  
  fn sr_program(v0)
    tail g2_closure_main(v0)

A record update reads the fields it keeps and allocates a new record.

  $ sari build --emit-ir update.sari
  fn g1_update_shift(v0)
    let v1 = field v0.0 of 2
    let v2 = unboxed sr_int(v1)
    let v3 = unboxed sr_int64_add(v2, (int64_t)1ULL)
    let v4 = field v0.1 of 2
    let v5 = prim sr_mkint(v3) borrows
    let v6 = alloc #0(v5, v4)
    return v6
  
  fn g2_update_main(v0)
    return SR_UNIT
  
  fn sr_program(v0)
    tail g2_update_main(v0)

A self tail call is a loop, any other tail call a `tail`.

  $ sari build --emit-ir tail.sari
  fn g1_tail_sum(int64 v0, int64 v1) -> int64
    let v2 = prim sr_int64_equal(v1, (int64_t)0ULL) borrows
    if v2 is #1
      return v0
    else
      let v3 = unboxed sr_int64_add(v0, v1)
      let v4 = unboxed sr_int64_sub(v1, (int64_t)1ULL)
      loop(v3, v4)
  
  fn g2_tail_triangle(int64 v0) -> int64
    tail g1_tail_sum((int64_t)0ULL, v0)
  
  fn g3_tail_main(v0)
    return SR_UNIT
  
  fn sr_program(v0)
    tail g3_tail_main(v0)

`[x | xs]` tests for a cons cell and reads its head and tail, and as an
expression allocates cells in front of the tail it is given.

  $ sari build --emit-ir cons.sari
  fn g1_cons_sum(int64 v0, v1) -> int64
    if v1 is nil
      return v0
    else
      if v1 is cons
        let v2 = field v1.0 of 2
        let v3 = field v1.1 of 2
        let v4 = unboxed sr_int(v2)
        let v5 = unboxed sr_int64_add(v0, v4)
        loop(v5, v3)
      else
        unreachable
  
  fn g2_cons_cons(int64 v0, v1)
    let v2 = prim sr_mkint(v0) borrows
    let v3 = alloc #0(v2, v1)
    let v4 = alloc #0(v2, v3)
    return v4
  
  fn g3_cons_main(v0)
    return SR_UNIT
  
  fn sr_program(v0)
    tail g3_cons_main(v0)

A top-level function takes and returns its `Float` parameters and result
as C doubles, and Float arithmetic and comparisons work on them: a literal is
a C literal, and a result would be boxed with `sr_mkfloat` only where a boxed
value is needed.

  $ sari build --emit-ir float.sari
  fn g1_float_norm(double v0, double v1) -> double
    let v2 = unboxed sr_double_mul(v0, v0)
    let v3 = unboxed sr_double_mul(v1, v1)
    let v4 = unboxed sr_double_add(v2, v3)
    let v5 = prim sr_double_gt(v4, 0x1p+0) borrows
    if v5 is #1
      let v6 = unboxed sr_double_mul(v0, v0)
      return v6
    else
      let v7 = unboxed sr_double_add(v1, 0x1p-1)
      return v7
  
  fn g2_float_main(v0)
    return SR_UNIT
  
  fn sr_program(v0)
    tail g2_float_main(v0)

In C the doubles are `double` parameters, locals and result.

  $ sari build --emit-c float.sari -o norm
  $ sed -n '/^static double g1_float_norm(double v[0-9]*, double v[0-9]*) {/,/^}/p' norm.c
  static double g1_float_norm(double v5, double v6) {
    V v11;
    double v13, v14, v9, v8, v7;
    SR_CHECK_STACK();
  top:
    v7 = sr_double_mul(v5, v5);
    v8 = sr_double_mul(v6, v6);
    v9 = sr_double_add(v7, v8);
    v11 = sr_double_gt(v9, 0x1p+0);
    if (v11 == SR_ENUM(1)) {
    sr_drop(v11);
    v14 = sr_double_mul(v5, v5);
    return v14;
    } else {
    sr_drop(v11);
    v13 = sr_double_add(v6, 0x1p-1);
    return v13;
    }
  }
  $ rm norm norm.c

`Int` parameters, results and arithmetic work the same way on C int64_t
values, also the arguments of a self tail call. A pattern on an Int tests the
int64_t.

  $ sari build --emit-ir int.sari
  fn g1_int_steps(int64 v0, int64 v1) -> int64
    if v0 is 1
      return v1
    else
      let v2 = unboxed sr_int64_rem(v0, (int64_t)4ULL)
      if v2 is 0
        let v3 = unboxed sr_int64_div(v0, (int64_t)4ULL)
        let v4 = unboxed sr_int64_add(v1, (int64_t)1ULL)
        loop(v3, v4)
      else
        let v5 = unboxed sr_int64_mul((int64_t)3ULL, v0)
        let v6 = unboxed sr_int64_add(v5, (int64_t)1ULL)
        let v7 = unboxed sr_int64_add(v1, (int64_t)1ULL)
        loop(v6, v7)
  
  fn g2_int_main(v0)
    return SR_UNIT
  
  fn sr_program(v0)
    tail g2_int_main(v0)
  $ sari build --emit-c int.sari -o steps
  $ sed -n '/^static int64_t g1_int_steps(int64_t v[0-9]*, int64_t v[0-9]*) {/,/^}/p' steps.c | grep -E '^ *(int64_t|if|return) '
    int64_t v12, v11, v10, v9, v8, v7;
    if (v5 == (int64_t)1ULL) {
    return v6;
    if (v7 == (int64_t)0ULL) {
    int64_t t0 = v8;
    int64_t t1 = v9;
    int64_t t0 = v11;
    int64_t t1 = v12;
  $ rm steps steps.c

Nothing is written next to the files.

  $ ls
  closure.sari
  cons.sari
  float.sari
  int.sari
  shape.sari
  tail.sari
  update.sari
