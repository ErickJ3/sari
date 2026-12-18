static int sr_text_order(V a, V b) {
  sr_text *x = sr_txt(a), *y = sr_txt(b);
  int64_t n = x->len < y->len ? x->len : y->len;
  int c = memcmp(x->bytes, y->bytes, (size_t)n);
  if (c != 0) return c < 0 ? -1 : 1;
  return (x->len > y->len) - (x->len < y->len);
}

/* Structural equality, IEEE on every Float. Borrows both. */
static int sr_eq(V a, V b) {
  SR_CHECK_STACK();
  for (;;) {
    if (!sr_is_ptr(a) || !sr_is_ptr(b)) return a == b;
    sr_header *x = (sr_header *)a, *y = (sr_header *)b;
    if (x->tag != y->tag) return 0;
    switch (x->tag) {
    case SR_BOXED_INT:
      return sr_int(a) == sr_int(b);
    case SR_FLOAT:
      return sr_double(a) == sr_double(b);
    case SR_TEXT:
    case SR_BYTES:
      return sr_text_order(a, b) == 0;
    case SR_CLOSURE:
      return 0;
    default: {
      if (x->count != y->count) return 0;
      int n = x->count;
      if (n == 0) return 1;
      for (int i = 0; i < n - 1; i++)
        if (!sr_eq(SR_F(a, i), SR_F(b, i))) return 0;
      a = SR_F(a, n - 1);
      b = SR_F(b, n - 1);
      break;
    }
    }
  }
}

static V sr_equal(V a, V b) { return SR_BOOL(sr_eq(a, b)); }
static V sr_not_equal(V a, V b) { return SR_BOOL(!sr_eq(a, b)); }
static V sr_int_equal(V a, V b) { return SR_BOOL(sr_int(a) == sr_int(b)); }
static V sr_int_not_equal(V a, V b) { return SR_BOOL(sr_int(a) != sr_int(b)); }
static V sr_int64_equal(int64_t a, int64_t b) { return SR_BOOL(a == b); }
static V sr_int64_not_equal(int64_t a, int64_t b) { return SR_BOOL(a != b); }
static V sr_float_equal(V a, V b) { return SR_BOOL(sr_double(a) == sr_double(b)); }
static V sr_float_not_equal(V a, V b) {
  return SR_BOOL(sr_double(a) != sr_double(b));
}
static V sr_double_equal(double a, double b) { return SR_BOOL(a == b); }
static V sr_double_not_equal(double a, double b) { return SR_BOOL(a != b); }
static V sr_not(V a) { return SR_BOOL(a != SR_TRUE); }

static V sr_int_compare(V a, V b) { return SR_INT_IMM(sr_int_order(a, b)); }
static V sr_int64_compare(int64_t a, int64_t b) {
  return SR_INT_IMM(sr_int64_order(a, b));
}
static V sr_float_compare(V a, V b) { return SR_INT_IMM(sr_float_order(a, b)); }
static V sr_double_compare(double a, double b) {
  return SR_INT_IMM(sr_double_order(a, b));
}
static V sr_text_compare(V a, V b) { return SR_INT_IMM(sr_text_order(a, b)); }

#define SR_COMPARISONS(type, T)                                                \
  static V sr_##type##_lt(T a, T b) { return SR_BOOL(sr_##type##_order(a, b) < 0); } \
  static V sr_##type##_le(T a, T b) { return SR_BOOL(sr_##type##_order(a, b) <= 0); } \
  static V sr_##type##_gt(T a, T b) { return SR_BOOL(sr_##type##_order(a, b) > 0); } \
  static V sr_##type##_ge(T a, T b) { return SR_BOOL(sr_##type##_order(a, b) >= 0); }
SR_COMPARISONS(int, V)
SR_COMPARISONS(int64, int64_t)
SR_COMPARISONS(float, V)
SR_COMPARISONS(double, double)
SR_COMPARISONS(text, V)

static V sr_sign_lt(V order) { return SR_BOOL(sr_int(order) < 0); }
static V sr_sign_le(V order) { return SR_BOOL(sr_int(order) <= 0); }
static V sr_sign_gt(V order) { return SR_BOOL(sr_int(order) > 0); }
static V sr_sign_ge(V order) { return SR_BOOL(sr_int(order) >= 0); }
