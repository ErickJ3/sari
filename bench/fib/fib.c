#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

static int64_t fib(int64_t n) {
  if (n == 0) return 0;
  if (n == 1) return 1;
  return fib(n - 1) + fib(n - 2);
}

int main(int argc, char **argv) {
  if (argc != 2) {
    puts("usage: fib SIZE");
    return 1;
  }
  printf("%" PRId64 "\n", fib(atoll(argv[1])));
  return 0;
}
