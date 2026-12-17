#include <stdio.h>
#include <stdlib.h>

/* The calls stay tail calls, as in the Voxi version; cc -O2 turns them
   into jumps, so the stack does not grow with the size. */

#define MODULUS 1000003

static long count(long n, long total) {
  if (n == 0) return total;
  return count(n - 1, (total + n % 7) % MODULUS);
}

static long pong(long n, long total);

static long ping(long n, long total) {
  if (n == 0) return total;
  return pong(n - 1, (total + 1) % MODULUS);
}

static long pong(long n, long total) {
  if (n == 0) return total;
  return ping(n - 1, total * 3 % MODULUS);
}

typedef long (*Step)(long n, long total);

static long hop(Step next, long n, long total) {
  if (n == 0) return total;
  return next(n - 1, (total + n) % MODULUS);
}

static long jump(long n, long total) {
  return hop(jump, n, total * 2 % MODULUS);
}

int main(int argc, char **argv) {
  if (argc != 2) {
    puts("usage: tailcalls SIZE");
    return 1;
  }
  long n = atol(argv[1]);
  printf("%ld\n", count(n, 0) + ping(n, 1) + jump(n, 1));
  return 0;
}
