/* Host adapters for pure Float bindings whose C is a macro, a cast, a
   checked conversion or locale-independent formatting. */
#include <float.h>
#include <locale.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef __APPLE__
#include <xlocale.h>
#endif

static _Bool sr_host_is_nan(double x) { return isnan(x); }

/* Rounds to nearest, ties to even, in the default rounding mode. */
static double sr_host_float_of_int(int64_t n) { return (double)n; }

/* NaN fails both comparisons. The bounds keep the cast defined. */
static sr_maybe_int sr_host_integer(double x) {
  if (x >= -0x1p63 && x < 0x1p63)
    return (sr_maybe_int){SR_FOREIGN_JUST, (int64_t)x};
  return (sr_maybe_int){SR_FOREIGN_NOTHING, 0};
}

static sr_maybe_int sr_host_round(double x) { return sr_host_integer(round(x)); }
static sr_maybe_int sr_host_floor(double x) { return sr_host_integer(floor(x)); }
static sr_maybe_int sr_host_ceil(double x) { return sr_host_integer(ceil(x)); }

/* The smallest binary64 subnormal is 2^-1074. */
enum {
  SR_FIXED_PLACES = DBL_MANT_DIG - DBL_MIN_EXP,
  SR_FIXED_SIZE = DBL_MAX_10_EXP + 1 + SR_FIXED_PLACES + 3
};

/* printf rounds ties to even. The C locale is set for this thread only, so
   the caller's numeric locale is left as it was. It is made once, since a
   newlocale per call costs more than the formatting. */
static sr_owned_text sr_host_fixed(int64_t places, double x) {
  char buffer[SR_FIXED_SIZE];
  int len;
  if (isnan(x)) len = snprintf(buffer, SR_FIXED_SIZE, "nan");
  else if (isinf(x)) len = snprintf(buffer, SR_FIXED_SIZE, "%s", x < 0 ? "-inf" : "inf");
  else {
    int precision = places < 0 ? 0 : places > SR_FIXED_PLACES ? SR_FIXED_PLACES : (int)places;
    static locale_t numeric;
    if (!numeric) numeric = newlocale(LC_NUMERIC_MASK, "C", (locale_t)0);
    if (!numeric) abort();
    locale_t previous = uselocale(numeric);
    if (!previous) abort();
    len = snprintf(buffer, SR_FIXED_SIZE, "%.*f", precision, x);
    if (!uselocale(previous)) abort();
  }
  if (len < 0 || len >= SR_FIXED_SIZE) abort();
  char *data = malloc((size_t)len);
  if (data) memcpy(data, buffer, (size_t)len);
  return (sr_owned_text){data, (size_t)len};
}
