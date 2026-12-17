#include <stdio.h>
#include <stdlib.h>

/* Voxi rounds every Float operation on its own; a fused multiply-add would
   change escape counts. */
#pragma STDC FP_CONTRACT OFF

static long escape(double cx, double cy) {
  double x = 0.0, y = 0.0;
  long i = 0;
  for (; i < 50; i++) {
    double xx = x * x, yy = y * y;
    if (xx + yy > 4.0) break;
    y = 2.0 * x * y + cy;
    x = xx - yy + cx;
  }
  return i;
}

int main(int argc, char **argv) {
  if (argc != 2) {
    puts("usage: floatmath SIZE");
    return 1;
  }
  long n = atol(argv[1]);
  double step = 2.5 / (double)n;
  long total = 0;
  double cy = -1.25;
  for (long j = 0; j < n; j++, cy += step) {
    double cx = -2.0;
    for (long i = 0; i < n; i++, cx += step) total += escape(cx, cy);
  }
  printf("%ld\n", total);
  return 0;
}
