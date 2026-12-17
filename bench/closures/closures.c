#include <stdio.h>
#include <stdlib.h>

#define MODULUS 1000003

typedef struct Closure {
  long (*code)(const struct Closure *self, long x);
  long i;
  struct Closure *f, *g;
} Closure;

static Closure *closure(long (*code)(const Closure *, long), long i,
                        Closure *f, Closure *g) {
  Closure *c = malloc(sizeof *c);
  if (!c) {
    perror("malloc");
    exit(1);
  }
  c->code = code;
  c->i = i;
  c->f = f;
  c->g = g;
  return c;
}

static long call(const Closure *c, long x) { return c->code(c, x); }

static long add(const Closure *self, long b) {
  return (self->i + b) % MODULUS;
}

static long scale(const Closure *self, long x) {
  return (x * 3 + self->i) % MODULUS;
}

static long compose(const Closure *self, long x) {
  return call(self->f, call(self->g, x));
}

static long step(long i, long total) {
  Closure *composed =
      closure(compose, 0, closure(add, i, NULL, NULL),
              closure(scale, i, NULL, NULL));
  long result = call(composed, total);
  free(composed->f);
  free(composed->g);
  free(composed);
  return result;
}

int main(int argc, char **argv) {
  if (argc != 2) {
    puts("usage: closures SIZE");
    return 1;
  }
  long n = atol(argv[1]);
  long total = 1;
  for (long i = 0; i < n; i++) total = step(i, total);
  printf("%ld\n", total);
  return 0;
}
