#include <stdio.h>
#include <stdlib.h>

/* The tree is owned uniquely, so reassociating and folding update its nodes
   in place; only building it allocates. */

typedef enum { VAR, VAL, ADD, MUL } Kind;

typedef struct Expr {
  Kind kind;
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
  e->value = value;
  e->left = left;
  e->right = right;
  return e;
}

static Expr *make(int n, long v) {
  if (n == 0) return v == 0 ? node(VAR, 1, NULL, NULL) : node(VAL, v, NULL, NULL);
  Expr *left = make(n - 1, v + 1);
  return node(ADD, 0, left, make(n - 1, v > 0 ? v - 1 : 0));
}

static int is_operator(const Expr *e) { return e->kind == ADD || e->kind == MUL; }

/* Links [e2] after the last operand of the chain [e1] of nodes of the kind
   of [link], using [link] as the new node. */
static Expr *append(Expr *link, Expr *e1, Expr *e2) {
  if (e1->kind != link->kind) {
    link->left = e1;
    link->right = e2;
    return link;
  }
  Expr *last = e1;
  while (last->right->kind == link->kind) last = last->right;
  link->left = last->right;
  link->right = e2;
  last->right = link;
  return e1;
}

static Expr *reassoc(Expr *e) {
  if (!is_operator(e)) return e;
  Expr *left = reassoc(e->left);
  return append(e, left, reassoc(e->right));
}

static long apply(Kind kind, long a, long b) {
  return (long)(kind == ADD ? (unsigned long)a + (unsigned long)b
                            : (unsigned long)a * (unsigned long)b);
}

/* Folds [e], whose operands are folded already. */
static Expr *fold_node(Expr *e) {
  Expr *l = e->left, *r = e->right;
  if (l->kind != VAL) return e;
  if (r->kind == VAL) {
    e->value = apply(e->kind, l->value, r->value);
    e->kind = VAL;
    free(l);
    free(r);
  } else if (r->kind == e->kind) {
    Expr *constant = r->right->kind == VAL  ? r->right
                     : r->left->kind == VAL ? r->left
                                            : NULL;
    if (constant) {
      l->value = apply(e->kind, l->value, constant->value);
      e->right = constant == r->right ? r->left : r->right;
      free(constant);
      free(r);
    }
  }
  return e;
}

/* A reassociated chain is as long as the tree has leaves, so its right
   spine is walked with a stack linked through the right pointers, not with
   recursion. */
static Expr *const_fold(Expr *e) {
  Expr *pending = NULL;
  while (is_operator(e)) {
    e->left = const_fold(e->left);
    Expr *right = e->right;
    e->right = pending;
    pending = e;
    e = right;
  }
  while (pending) {
    Expr *parent = pending;
    pending = parent->right;
    parent->right = e;
    e = fold_node(parent);
  }
  return e;
}

static long count(const Expr *e) {
  long total = 1;
  for (; is_operator(e); e = e->right) total += count(e->left) + 1;
  return total;
}

static void release(Expr *e) {
  while (is_operator(e)) {
    Expr *right = e->right;
    release(e->left);
    free(e);
    e = right;
  }
  free(e);
}

int main(int argc, char **argv) {
  if (argc != 2) {
    puts("usage: cfold SIZE");
    return 1;
  }
  long n = atol(argv[1]);
  long total = 0;
  for (long i = 0; i < n; i++) {
    Expr *e = const_fold(reassoc(make(16, 1)));
    total += count(e);
    release(e);
  }
  printf("%ld\n", total);
  return 0;
}
