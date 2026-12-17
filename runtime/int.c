/* Int arithmetic runs on uint64_t, so that overflow wraps without
   undefined behaviour. */

static V vx_box_int(int64_t n) {
  vx_boxed_int *b = vx_alloc(sizeof(vx_boxed_int), VX_BOXED_INT, 0, 0);
  b->i = n;
  return (V)b;
}

static inline int64_t vx_int(V v) {
  return (v & 1) ? (int64_t)((v >> 1) | (v & (UINT64_C(1) << 63)))
                 : ((vx_boxed_int *)v)->i;
}

static inline V vx_mkint(int64_t n) {
  if ((((uint64_t)n + (UINT64_C(1) << 62)) >> 63) == 0) return VX_INT_IMM(n);
  return vx_box_int(n);
}

static inline V vx_int_add(V a, V b) {
  return vx_mkint((int64_t)((uint64_t)vx_int(a) + (uint64_t)vx_int(b)));
}
static inline V vx_int_sub(V a, V b) {
  return vx_mkint((int64_t)((uint64_t)vx_int(a) - (uint64_t)vx_int(b)));
}
static inline V vx_int_mul(V a, V b) {
  return vx_mkint((int64_t)((uint64_t)vx_int(a) * (uint64_t)vx_int(b)));
}
static V vx_int_div(V a, V b) {
  int64_t x = vx_int(a), y = vx_int(b);
  if (y == 0) return VX_INT_IMM(0);
  if (y == -1) return vx_mkint((int64_t)(0 - (uint64_t)x));
  return vx_mkint(x / y);
}
static V vx_int_rem(V a, V b) {
  int64_t x = vx_int(a), y = vx_int(b);
  if (y == 0) return vx_mkint(x);
  if (y == -1) return VX_INT_IMM(0);
  return vx_mkint(x % y);
}

static inline int vx_int_order(V a, V b) {
  int64_t x = vx_int(a), y = vx_int(b);
  return (x > y) - (x < y);
}
