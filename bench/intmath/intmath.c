#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>

/* Voxi's Int wraps, so every product and sum that may overflow is done in
   uint64_t and read back as int64_t. */

static int64_t wrap(uint64_t x) { return (int64_t)x; }

static int64_t next(int64_t x) {
  return wrap((uint64_t)x * 6364136223846793005u + 1442695040888963407u);
}

static int64_t collatz(int64_t n) {
  int64_t steps = 0;
  while (n != 1) {
    n = n % 2 == 0 ? n / 2 : 3 * n + 1;
    steps++;
  }
  return steps;
}

static int64_t start(int64_t x) {
  int64_t r = x % 1000000;
  return r < 0 ? 1 - r : r + 1;
}

int main(int argc, char **argv) {
  if (argc != 2) {
    puts("usage: intmath SIZE");
    return 1;
  }
  long n = atol(argv[1]);
  int64_t x = 42, hash = 0;
  for (long i = 0; i < n; i++) {
    x = next(x);
    hash = wrap((uint64_t)hash * 31 + (uint64_t)collatz(start(x)) +
                (uint64_t)(x / 1000003));
  }
  printf("%" PRId64 "\n", hash);
  return 0;
}
