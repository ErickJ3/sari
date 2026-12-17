#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

/* The tree is owned uniquely, so every node a functional insert would
   rebuild is updated in place instead; only a new leaf allocates. */

typedef enum { RED, BLACK } Color;

typedef struct Node {
  Color color;
  struct Node *left, *right;
  long key;
  bool value;
} Node;

static Node *set(Node *t, Color color, Node *left, long key, bool value,
                 Node *right) {
  t->color = color;
  t->left = left;
  t->key = key;
  t->value = value;
  t->right = right;
  return t;
}

static bool is_red(const Node *t) { return t && t->color == RED; }

static Node *balance_left(Node *l, long k, bool v, Node *r, Node *parent) {
  if (is_red(l->left)) {
    Node *x = l->left;
    set(x, BLACK, x->left, x->key, x->value, x->right);
    set(parent, BLACK, l->right, k, v, r);
    return set(l, RED, x, l->key, l->value, parent);
  }
  if (is_red(l->right)) {
    Node *x = l->right;
    Node *rx = x->right;
    set(l, BLACK, l->left, l->key, l->value, x->left);
    set(parent, BLACK, rx, k, v, r);
    return set(x, RED, l, x->key, x->value, parent);
  }
  set(l, RED, l->left, l->key, l->value, l->right);
  return set(parent, BLACK, l, k, v, r);
}

static Node *balance_right(Node *l, long k, bool v, Node *r, Node *parent) {
  if (is_red(r->left)) {
    Node *x = r->left;
    Node *lx = x->left;
    set(r, BLACK, x->right, r->key, r->value, r->right);
    set(parent, BLACK, l, k, v, lx);
    return set(x, RED, parent, x->key, x->value, r);
  }
  if (is_red(r->right)) {
    Node *x = r->right;
    set(x, BLACK, x->left, x->key, x->value, x->right);
    set(parent, BLACK, l, k, v, r->left);
    return set(r, RED, parent, r->key, r->value, x);
  }
  set(r, RED, r->left, r->key, r->value, r->right);
  return set(parent, BLACK, l, k, v, r);
}

static Node *ins(Node *t, long k, bool v) {
  if (!t) {
    Node *leaf = malloc(sizeof *leaf);
    if (!leaf) {
      perror("malloc");
      exit(1);
    }
    return set(leaf, RED, NULL, k, v, NULL);
  }
  if (k == t->key) {
    t->value = v;
    return t;
  }
  if (t->color == RED) {
    if (k < t->key)
      t->left = ins(t->left, k, v);
    else
      t->right = ins(t->right, k, v);
    return t;
  }
  if (k < t->key) {
    if (is_red(t->left))
      return balance_left(ins(t->left, k, v), t->key, t->value, t->right, t);
    t->left = ins(t->left, k, v);
  } else {
    if (is_red(t->right))
      return balance_right(t->left, t->key, t->value, ins(t->right, k, v), t);
    t->right = ins(t->right, k, v);
  }
  return t;
}

static Node *insert(Node *t, long k, bool v) {
  bool red = is_red(t);
  t = ins(t, k, v);
  if (red) t->color = BLACK;
  return t;
}

static long count(const Node *t, long total) {
  if (!t) return total;
  return count(t->right, count(t->left, total) + t->value);
}

static void release(Node *t) {
  if (!t) return;
  release(t->left);
  release(t->right);
  free(t);
}

int main(int argc, char **argv) {
  if (argc != 2) {
    puts("usage: rbtree SIZE");
    return 1;
  }
  long n = atol(argv[1]);
  Node *t = NULL;
  for (long i = n - 1; i >= 0; i--) t = insert(t, i, i % 10 == 0);
  printf("%ld\n", count(t, 0));
  release(t);
  return 0;
}
