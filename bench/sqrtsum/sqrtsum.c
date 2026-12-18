#include <math.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
  if (argc != 2) {
    puts("usage: sqrtsum SIZE");
    return 1;
  }
  long n = atol(argv[1]);
  double total = 0.0;
  long nans = 0;
  for (long i = 0; i < n; i++) {
    double root = sqrt((double)(i - n / 2));
    if (isnan(root)) nans++;
    else total += root;
  }
  printf("%ld\n", (long)round(total) + nans);
  return 0;
}
