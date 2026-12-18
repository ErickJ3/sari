/* Int arithmetic runs on uint64_t, so that overflow wraps without
   undefined behaviour. */

static V sr_box_int(int64_t n) {
  sr_boxed_int *b = sr_alloc(sizeof(sr_boxed_int), SR_BOXED_INT, 0);
  b->i = n;
  return (V)b;
}

static inline int64_t sr_int(V v) {
  return (v & 1) ? (int64_t)((v >> 1) | (v & (UINT64_C(1) << 63)))
                 : ((sr_boxed_int *)v)->i;
}

static inline V sr_mkint(int64_t n) {
  if ((((uint64_t)n + (UINT64_C(1) << 62)) >> 63) == 0) return SR_INT_IMM(n);
  return sr_box_int(n);
}

static inline int64_t sr_int64_add(int64_t a, int64_t b) {
  return (int64_t)((uint64_t)a + (uint64_t)b);
}
static inline int64_t sr_int64_sub(int64_t a, int64_t b) {
  return (int64_t)((uint64_t)a - (uint64_t)b);
}
static inline int64_t sr_int64_mul(int64_t a, int64_t b) {
  return (int64_t)((uint64_t)a * (uint64_t)b);
}
static inline int64_t sr_int64_div(int64_t x, int64_t y) {
  if (y == 0) return 0;
  if (y == -1) return (int64_t)(0 - (uint64_t)x);
  return x / y;
}
static inline int64_t sr_int64_rem(int64_t x, int64_t y) {
  if (y == 0) return x;
  if (y == -1) return 0;
  return x % y;
}

static inline V sr_int_add(V a, V b) {
  return sr_mkint(sr_int64_add(sr_int(a), sr_int(b)));
}
static inline V sr_int_sub(V a, V b) {
  return sr_mkint(sr_int64_sub(sr_int(a), sr_int(b)));
}
static inline V sr_int_mul(V a, V b) {
  return sr_mkint(sr_int64_mul(sr_int(a), sr_int(b)));
}
static V sr_int_div(V a, V b) {
  return sr_mkint(sr_int64_div(sr_int(a), sr_int(b)));
}
static V sr_int_rem(V a, V b) {
  return sr_mkint(sr_int64_rem(sr_int(a), sr_int(b)));
}

static inline int sr_int64_order(int64_t x, int64_t y) {
  return (x > y) - (x < y);
}
static inline int sr_int_order(V a, V b) {
  return sr_int64_order(sr_int(a), sr_int(b));
}
