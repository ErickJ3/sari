#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

/* A derivative shares subexpressions with the expression it came from, so
   nodes are reference counted. Every function below takes ownership of its
   Expr arguments, except d and count, which only read theirs. */

typedef enum { VAL, VAR, ADD, MUL, POW, LN } Kind;

typedef struct Expr {
  Kind kind;
  long refs;
  long value;
  struct Expr *left, *right;
} Expr;

static Expr *node(Kind kind, long value, Expr *left, Expr *right) {
  Expr *e = malloc(sizeof *e);
  if (!e) {
    perror("malloc");
    exit(1);
  }
  e->kind = kind;
  e->refs = 1;
  e->value = value;
  e->left = left;
  e->right = right;
  return e;
}

static Expr *val(long value) { return node(VAL, value, NULL, NULL); }

static Expr *share(Expr *e) {
  e->refs++;
  return e;
}

static void drop(Expr *e) {
  if (--e->refs > 0) return;
  if (e->left) drop(e->left);
  if (e->right) drop(e->right);
  free(e);
}

static bool is_val(const Expr *e, long value) {
  return e->kind == VAL && e->value == value;
}

static long wrap_add(long a, long b) {
  return (long)((unsigned long)a + (unsigned long)b);
}

static long wrap_mul(long a, long b) {
  return (long)((unsigned long)a * (unsigned long)b);
}

static long pown(long a, long b) {
  if (b == 0) return 1;
  if (b == 1) return a;
  long c = pown(a, b / 2);
  return b % 2 == 0 ? wrap_mul(c, c) : wrap_mul(wrap_mul(c, c), a);
}

/* Builds x + y or x * y, simplifying as the Sari add and mul do. */
static Expr *combine(Kind kind, Expr *x, Expr *y) {
  if (kind == MUL && (is_val(x, 0) || is_val(y, 0))) {
    drop(x);
    drop(y);
    return val(0);
  }
  long unit = kind == ADD ? 0 : 1;
  if (is_val(x, unit)) {
    drop(x);
    return y;
  }
  if (is_val(y, unit)) {
    drop(y);
    return x;
  }
  if (x->kind == VAL && y->kind == VAL) {
    long a = x->value, b = y->value;
    drop(x);
    drop(y);
    return val(kind == ADD ? wrap_add(a, b) : wrap_mul(a, b));
  }
  if (y->kind == VAL) return combine(kind, y, x);
  if (y->kind == kind && y->left->kind == VAL) {
    Expr *b = share(y->left), *g = share(y->right);
    drop(y);
    if (x->kind == VAL) {
      long ab = kind == ADD ? wrap_add(x->value, b->value)
                            : wrap_mul(x->value, b->value);
      drop(x);
      drop(b);
      return combine(kind, val(ab), g);
    }
    return combine(kind, b, combine(kind, x, g));
  }
  if (x->kind == kind) {
    Expr *f = share(x->left), *g = share(x->right);
    drop(x);
    return combine(kind, f, combine(kind, g, y));
  }
  return node(kind, 0, x, y);
}

static Expr *add(Expr *x, Expr *y) { return combine(ADD, x, y); }

static Expr *mul(Expr *x, Expr *y) { return combine(MUL, x, y); }

static Expr *powr(Expr *x, Expr *y) {
  if (x->kind == VAL && y->kind == VAL) {
    long p = pown(x->value, y->value);
    drop(x);
    drop(y);
    return val(p);
  }
  if (is_val(y, 0)) {
    drop(x);
    drop(y);
    return val(1);
  }
  if (is_val(y, 1)) {
    drop(y);
    return x;
  }
  if (is_val(x, 0)) {
    drop(x);
    drop(y);
    return val(0);
  }
  return node(POW, 0, x, y);
}

static Expr *ln(Expr *f) {
  if (is_val(f, 1)) {
    drop(f);
    return val(0);
  }
  return node(LN, 0, f, NULL);
}

static Expr *d(const Expr *e) {
  Expr *f = e->left, *g = e->right;
  switch (e->kind) {
  case VAL:
    return val(0);
  case VAR:
    return val(1);
  case ADD:
    return add(d(f), d(g));
  case MUL:
    return add(mul(share(f), d(g)), mul(share(g), d(f)));
  case POW:
    return mul(powr(share(f), share(g)),
               add(mul(mul(share(g), d(f)), powr(share(f), val(-1))),
                   mul(ln(share(f)), d(g))));
  case LN:
    return mul(d(f), powr(share(f), val(-1)));
  }
  abort();
}

static long count(const Expr *e) {
  switch (e->kind) {
  case ADD:
  case MUL:
  case POW:
    return count(e->left) + count(e->right);
  case LN:
    return count(e->left);
  default:
    return 1;
  }
}

int main(int argc, char **argv) {
  if (argc != 2) {
    puts("usage: deriv SIZE");
    return 1;
  }
  long n = atol(argv[1]);
  Expr *e = powr(node(VAR, 0, NULL, NULL), node(VAR, 0, NULL, NULL));
  for (long i = 0; i < n; i++) {
    Expr *next = d(e);
    drop(e);
    e = next;
  }
  printf("%ld\n", count(e));
  drop(e);
  return 0;
}
