`sari build --emit-rc` prints the same functions as `--emit-ir`, after
`Perceus` has added the reference counting, then stops. `dup v` adds an
owner to `v`, `drop v` removes one; a `field` or `captured` read takes its
own reference. `reuse v` turns a cell whose owner is about to let it go into
a token, and `alloc ... reusing` fills that token instead of allocating.
A field read from a cell the code is about to let go is `borrowed`, and the
`drop` or `reuse` of the cell is `taking` it: a unique cell hands its own
reference to the field, a shared one dups it.

A value used twice is duplicated once.

  $ sari build --emit-rc twice.sari
  fn g1_twice_twice(v0)
    dup v0
    let v1 = alloc #0(v0, v0)
    return v1
  
  fn g2_twice_main(borrow v0)
    return SR_UNIT
  
  fn sr_program(v0)
    tail g2_twice_main(v0)

A value is dropped where it is used for the last time, in each branch.

  $ sari build --emit-rc last.sari
  fn g1_last_pick(v0, v1)
    if v0 is nil
      drop v0
      return v1
    else
      drop v1
      return v0
  
  fn g2_last_main(borrow v0)
    return SR_UNIT
  
  fn sr_program(v0)
    tail g2_last_main(v0)

A parameter passed on to another function moves there: no dup, no drop.

  $ sari build --emit-rc pass.sari
  fn g1_pass_size(borrow v0) -> int64
    if v0 is nil
      return (int64_t)0ULL
    else
      return (int64_t)1ULL
  
  fn g2_pass_measure(v0) -> int64
    tail g1_pass_size(v0)
  
  fn g3_pass_main(borrow v0)
    return SR_UNIT
  
  fn sr_program(v0)
    tail g3_pass_main(v0)

A function that only reads a parameter borrows it: a direct call keeps
its argument, and the function neither dups nor drops it. The fields it
reads from a borrowed parameter are borrowed too, without a reference of
their own. `rest` returns a field, which needs a reference of its own, so
its parameter stays owned, and the drop of the parameter gives the field
that reference.

  $ sari build --emit-rc borrow.sari
  fn g1_borrow_sum(borrow v0) -> int64
    if v0 is #0
      return (int64_t)0ULL
    else
      if v0 is #1
        let v1 = field v0.0 of 2 borrowed
        let v2 = field v0.1 of 2 borrowed
        let v3 = g1_borrow_sum(v2)
        let v4 = unboxed sr_int(v1)
        let v5 = unboxed sr_int64_add(v4, v3)
        return v5
      else
        unreachable
  
  fn g2_borrow_twice(borrow v0) -> int64
    let v1 = g1_borrow_sum(v0)
    let v2 = g1_borrow_sum(v0)
    let v3 = unboxed sr_int64_add(v1, v2)
    return v3
  
  fn g3_borrow_rest(v0)
    if v0 is #0
      drop v0
      return SR_ENUM(0)
    else
      if v0 is #1
        let v1 = field v0.1 of 2 borrowed
        drop v0 taking 1 of 2
        return v1
      else
        drop v0
        unreachable
  
  fn g4_borrow_main(borrow v0)
    return SR_UNIT
  
  fn sr_program(v0)
    tail g4_borrow_main(v0)

A `when` that builds a cell of the same size as the one it took apart reuses
it.

  $ sari build --emit-rc reuse.sari
  fn g1_reuse_grow(v0)
    if v0 is #0
      let v1 = field v0.0 of 1 borrowed
      let v2 = reuse v0 taking 0 of 1
      let v3 = unboxed sr_int(v1)
      drop v1
      let v4 = unboxed sr_int64_add(v3, (int64_t)1ULL)
      let v5 = prim sr_mkint(v4) borrows
      let v6 = alloc #0(v5) reusing v2 in place
      return v6
    else
      if v0 is #1
        let v7 = field v0.0 of 1 borrowed
        let v8 = reuse v0 taking 0 of 1
        let v9 = unboxed sr_int(v7)
        drop v7
        let v10 = unboxed sr_int64_add(v9, (int64_t)1ULL)
        let v11 = prim sr_mkint(v10) borrows
        let v12 = alloc #1(v11) reusing v8 in place
        return v12
      else
        drop v0
        unreachable
  
  fn g2_reuse_main(borrow v0)
    return SR_UNIT
  
  fn sr_program(v0)
    tail g2_reuse_main(v0)

When a test showed the reused cell to be of the constructor allocated, the
cell keeps its header and the fields that already hold the new values: a
field read back from it, or the constructor without fields the test found
there. Only the key changes.

  $ sari build --emit-rc bump.sari | sed -n '/^fn g1_bump_bump/,/^$/p'
  fn g1_bump_bump(v0)
    if v0 is #1 && v0.0 is #0
      let v1 = field v0.1 of 4 borrowed
      let v2 = field v0.2 of 4 borrowed
      let v3 = field v0.3 of 4 borrowed
      let v4 = reuse v0 taking 1 2 3 of 4
      let v5 = unboxed sr_int(v2)
      drop v2
      let v6 = unboxed sr_int64_add(v5, (int64_t)1ULL)
      let v7 = prim sr_mkint(v6) borrows
      let v8 = alloc #1(SR_ENUM(0), v1, v7, v3) reusing v4 in place keeping 0 1 3
      return v8
    else
      return v0
  
  $ sari build --emit-c bump.sari -o bump
  $ sed -n '/^  if (v[0-9]*) {$/,/^  }$/p' bump.c
    if (v19) {
    v10 = sr_reuse_in_place(v19);
    SR_F(v10, 2) = v18;
    } else {
    v10 = sr_con(0, 1, 4);
    SR_F(v10, 0) = SR_ENUM(0);
    SR_F(v10, 1) = v6;
    SR_F(v10, 2) = v18;
    SR_F(v10, 3) = v8;
    }
  $ rm bump bump.c

A closure owns what it captures; its code drops the closure once it has read
the captured values.

  $ sari build --emit-rc capture.sari
  code fn6_lambda(v0, v1)
    drop v1
    let v2 = captured v0.0
    drop v0
    return v2
  
  fn g1_capture_always(v0)
    let v1 = closure fn6_lambda/1 [v0]
    return v1
  
  fn g2_capture_main(borrow v0)
    return SR_UNIT
  
  fn sr_program(v0)
    tail g2_capture_main(v0)

An early return through `try` drops what the rest of the function would
have used.

  $ sari build --emit-rc early.sari
  fn g1_early_pair(v0, v1)
    if v1 is #1
      let v2 = field v1.0 of 1 borrowed
      let v3 = reuse v1 taking 0 of 1
      let v4 = alloc #0(v0, v2)
      let v5 = alloc #1(v4) reusing v3 in place
      return v5
    else
      drop v0
      return v1
  
  fn g2_early_main(borrow v0)
    return SR_UNIT
  
  fn sr_program(v0)
    tail g2_early_main(v0)

A field read and then dropped while its cell lives on needs neither a dup
nor a drop: when `keep` holds, `swap` reads `a` and `b` and returns `pair`
untouched.

  $ sari build --emit-rc fuse.sari
  fn g1_fuse_swap(borrow v0, v1)
    if v1 is #0
      let v2 = field v1.0 of 2 borrowed
      let v3 = field v1.1 of 2 borrowed
      if v0 is #1
        return v1
      else
        let v4 = reuse v1 taking 0 1 of 2
        let v5 = alloc #0(v3, v2) reusing v4 in place
        return v5
    else
      drop v1
      unreachable
  
  fn g2_fuse_main(borrow v0)
    return SR_UNIT
  
  fn sr_program(v0)
    tail g2_fuse_main(v0)

Nothing is written next to the files.

  $ ls
  borrow.sari
  bump.sari
  capture.sari
  early.sari
  fuse.sari
  last.sari
  pass.sari
  reuse.sari
  twice.sari

A call through a closure or a dictionary reaches the function's `_code`,
which owns its arguments, so it drops the ones the function borrows.

  $ sari build --emit-c borrow.sari -o borrow && sed -n '/^static V g1_borrow_sum_code.*{$/,/^}/p' borrow.c
  static V g1_borrow_sum_code(V self, V *a) {
    (void)self;
    (void)a;
    {
    V r = sr_mkint(g1_borrow_sum(a[0]));
    sr_drop(a[0]);
    return r;
    }
  }

In C, the drop of a cell whose fields were taken tests whether it is
unique.

  $ sed -n '/^static V g3_borrow_rest(V v16) {$/,/^}/p' borrow.c
  static V g3_borrow_rest(V v16) {
    V v17;
    SR_CHECK_STACK();
  top:
    if (v16 == SR_ENUM(0)) {
    sr_drop(v16);
    return SR_ENUM(0);
    } else {
    if (sr_is_ptr(v16)) {
    v17 = SR_F(v16, 1);
    if (sr_unique(v16)) {
    sr_drop(SR_F(v16, 0));
    sr_free_cell(v16);
    } else {
    sr_dup(SR_F(v16, 1));
    sr_decref(v16);
    }
    return v17;
    } else {
    sr_drop(v16);
    return sr_unreachable();
    }
    }
  }
