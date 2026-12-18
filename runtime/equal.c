static int vx_text_order(V a, V b) {
  vx_text *x = vx_txt(a), *y = vx_txt(b);
  int64_t n = x->len < y->len ? x->len : y->len;
  int c = memcmp(x->bytes, y->bytes, (size_t)n);
  if (c != 0) return c < 0 ? -1 : 1;
  return (x->len > y->len) - (x->len < y->len);
}

/* Structural equality, IEEE on every Float. Borrows both. */
static int vx_eq(V a, V b) {
  VX_CHECK_STACK();
  for (;;) {
    if (!vx_is_ptr(a) || !vx_is_ptr(b)) return a == b;
    vx_header *x = (vx_header *)a, *y = (vx_header *)b;
    if (x->tag != y->tag) return 0;
    switch (x->tag) {
    case VX_BOXED_INT:
      return vx_int(a) == vx_int(b);
    case VX_FLOAT:
      return vx_double(a) == vx_double(b);
    case VX_TEXT:
    case VX_BYTES:
      return vx_text_order(a, b) == 0;
    case VX_CLOSURE:
      return 0;
    default: {
      if (x->count != y->count) return 0;
      int n = x->count;
      if (n == 0) return 1;
      for (int i = 0; i < n - 1; i++)
        if (!vx_eq(VX_F(a, i), VX_F(b, i))) return 0;
      a = VX_F(a, n - 1);
      b = VX_F(b, n - 1);
      break;
    }
    }
  }
}

static V vx_equal(V a, V b) { return VX_BOOL(vx_eq(a, b)); }
static V vx_not_equal(V a, V b) { return VX_BOOL(!vx_eq(a, b)); }
static V vx_int_equal(V a, V b) { return VX_BOOL(vx_int(a) == vx_int(b)); }
static V vx_int_not_equal(V a, V b) { return VX_BOOL(vx_int(a) != vx_int(b)); }
static V vx_int64_equal(int64_t a, int64_t b) { return VX_BOOL(a == b); }
static V vx_int64_not_equal(int64_t a, int64_t b) { return VX_BOOL(a != b); }
static V vx_float_equal(V a, V b) { return VX_BOOL(vx_double(a) == vx_double(b)); }
static V vx_float_not_equal(V a, V b) {
  return VX_BOOL(vx_double(a) != vx_double(b));
}
static V vx_double_equal(double a, double b) { return VX_BOOL(a == b); }
static V vx_double_not_equal(double a, double b) { return VX_BOOL(a != b); }
static V vx_not(V a) { return VX_BOOL(a != VX_TRUE); }

static V vx_int_compare(V a, V b) { return VX_INT_IMM(vx_int_order(a, b)); }
static V vx_int64_compare(int64_t a, int64_t b) {
  return VX_INT_IMM(vx_int64_order(a, b));
}
static V vx_float_compare(V a, V b) { return VX_INT_IMM(vx_float_order(a, b)); }
static V vx_double_compare(double a, double b) {
  return VX_INT_IMM(vx_double_order(a, b));
}
static V vx_text_compare(V a, V b) { return VX_INT_IMM(vx_text_order(a, b)); }

#define VX_COMPARISONS(type, T)                                                \
  static V vx_##type##_lt(T a, T b) { return VX_BOOL(vx_##type##_order(a, b) < 0); } \
  static V vx_##type##_le(T a, T b) { return VX_BOOL(vx_##type##_order(a, b) <= 0); } \
  static V vx_##type##_gt(T a, T b) { return VX_BOOL(vx_##type##_order(a, b) > 0); } \
  static V vx_##type##_ge(T a, T b) { return VX_BOOL(vx_##type##_order(a, b) >= 0); }
VX_COMPARISONS(int, V)
VX_COMPARISONS(int64, int64_t)
VX_COMPARISONS(float, V)
VX_COMPARISONS(double, double)
VX_COMPARISONS(text, V)

static V vx_sign_lt(V order) { return VX_BOOL(vx_int(order) < 0); }
static V vx_sign_le(V order) { return VX_BOOL(vx_int(order) <= 0); }
static V vx_sign_gt(V order) { return VX_BOOL(vx_int(order) > 0); }
static V vx_sign_ge(V order) { return VX_BOOL(vx_int(order) >= 0); }
