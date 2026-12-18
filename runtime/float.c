static V sr_mkfloat(double d) {
  sr_float *f = sr_alloc(sizeof(sr_float), SR_FLOAT, 0);
  f->d = d;
  return (V)f;
}

static inline double sr_double(V v) { return ((sr_float *)v)->d; }

static V sr_float_from_int(V n) { return sr_mkfloat((double)sr_int(n)); }

static V sr_float_add(V a, V b) { return sr_mkfloat(sr_double(a) + sr_double(b)); }
static V sr_float_sub(V a, V b) { return sr_mkfloat(sr_double(a) - sr_double(b)); }
static V sr_float_mul(V a, V b) { return sr_mkfloat(sr_double(a) * sr_double(b)); }
static V sr_float_div(V a, V b) { return sr_mkfloat(sr_double(a) / sr_double(b)); }
static V sr_float_rem(V a, V b) {
  return sr_mkfloat(fmod(sr_double(a), sr_double(b)));
}

static double sr_double_add(double a, double b) { return a + b; }
static double sr_double_sub(double a, double b) { return a - b; }
static double sr_double_mul(double a, double b) { return a * b; }
static double sr_double_div(double a, double b) { return a / b; }
static double sr_double_rem(double a, double b) { return fmod(a, b); }

/* A total order: -0.0 equals 0.0, NaN equals NaN and is above all. */
static int sr_double_order(double x, double y) {
  int nx = isnan(x), ny = isnan(y);
  if (nx || ny) return nx - ny;
  return (x > y) - (x < y);
}

static int sr_float_order(V a, V b) {
  return sr_double_order(sr_double(a), sr_double(b));
}

static V sr_float_sqrt(V x) { return sr_mkfloat(sqrt(sr_double(x))); }
static V sr_float_is_nan(V x) { return SR_BOOL(isnan(sr_double(x))); }

static V sr_float_integer(double x) {
  if (x >= -0x1p63 && x < 0x1p63) return sr_just(sr_mkint((int64_t)x));
  return SR_ENUM(SR_TAG_NOTHING);
}

static V sr_float_round(V x) { return sr_float_integer(round(sr_double(x))); }
static V sr_float_floor(V x) { return sr_float_integer(floor(sr_double(x))); }
static V sr_float_ceil(V x) { return sr_float_integer(ceil(sr_double(x))); }

static V sr_float_fixed(V places, V x) {
  char buffer[SR_FIXED_SIZE];
  int len = sr_format_fixed(buffer, sr_int(places), sr_double(x));
  return sr_text_of(buffer, (size_t)len);
}
