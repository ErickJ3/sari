/* Host adapters for pure Float bindings whose C is a macro or a cast. */
#include <math.h>
#include <stdint.h>

static _Bool sr_host_is_nan(double x) { return isnan(x); }

/* Rounds to nearest, ties to even, in the default rounding mode. */
static double sr_host_float_of_int(int64_t n) { return (double)n; }
