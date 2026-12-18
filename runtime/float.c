static V vx_mkfloat(double d) {
  vx_float *f = vx_alloc(sizeof(vx_float), VX_FLOAT, 0);
  f->d = d;
  return (V)f;
}

static inline double vx_double(V v) { return ((vx_float *)v)->d; }

static V vx_float_from_int(V n) { return vx_mkfloat((double)vx_int(n)); }

static V vx_float_add(V a, V b) { return vx_mkfloat(vx_double(a) + vx_double(b)); }
static V vx_float_sub(V a, V b) { return vx_mkfloat(vx_double(a) - vx_double(b)); }
static V vx_float_mul(V a, V b) { return vx_mkfloat(vx_double(a) * vx_double(b)); }
static V vx_float_div(V a, V b) { return vx_mkfloat(vx_double(a) / vx_double(b)); }
static V vx_float_rem(V a, V b) {
  return vx_mkfloat(fmod(vx_double(a), vx_double(b)));
}

static double vx_double_add(double a, double b) { return a + b; }
static double vx_double_sub(double a, double b) { return a - b; }
static double vx_double_mul(double a, double b) { return a * b; }
static double vx_double_div(double a, double b) { return a / b; }
static double vx_double_rem(double a, double b) { return fmod(a, b); }

/* A total order: -0.0 equals 0.0, NaN equals NaN and is above all. */
static int vx_double_order(double x, double y) {
  int nx = isnan(x), ny = isnan(y);
  if (nx || ny) return nx - ny;
  return (x > y) - (x < y);
}

static int vx_float_order(V a, V b) {
  return vx_double_order(vx_double(a), vx_double(b));
}
