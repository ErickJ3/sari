#include <float.h>
#include <locale.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#ifdef __APPLE__
#include <xlocale.h>
#endif

/* The smallest binary64 subnormal is 2^-1074. */
enum {
  SR_FIXED_PLACES = DBL_MANT_DIG - DBL_MIN_EXP,
  SR_FIXED_SIZE = DBL_MAX_10_EXP + 1 + SR_FIXED_PLACES + 3
};

static int sr_format_fixed(char *buffer, int64_t places, double x) {
  if (isnan(x)) return snprintf(buffer, SR_FIXED_SIZE, "nan");
  if (isinf(x)) return snprintf(buffer, SR_FIXED_SIZE, "%s", x < 0 ? "-inf" : "inf");
  int precision = places < 0 ? 0 : places > SR_FIXED_PLACES ? SR_FIXED_PLACES : (int)places;
  locale_t numeric = newlocale(LC_NUMERIC_MASK, "C", (locale_t)0);
  if (!numeric) abort();
  locale_t previous = uselocale(numeric);
  if (!previous) abort();
  int len = snprintf(buffer, SR_FIXED_SIZE, "%.*f", precision, x);
  if (!uselocale(previous)) abort();
  freelocale(numeric);
  if (len < 0 || len >= SR_FIXED_SIZE) abort();
  return len;
}
