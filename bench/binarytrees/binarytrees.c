#include <stdio.h>
#include <stdlib.h>

typedef struct Tree {
  struct Tree *left, *right;
} Tree;

static Tree *node(Tree *left, Tree *right) {
  Tree *t = malloc(sizeof *t);
  if (!t) {
    perror("malloc");
    exit(1);
  }
  t->left = left;
  t->right = right;
  return t;
}

static Tree *make(int depth) {
  if (depth == 0) return node(NULL, NULL);
  return node(make(depth - 1), make(depth - 1));
}

static long check(const Tree *t) {
  if (!t) return 0;
  return 1 + check(t->left) + check(t->right);
}

static void release(Tree *t) {
  if (!t) return;
  release(t->left);
  release(t->right);
  free(t);
}

static long check_and_release(Tree *t) {
  long count = check(t);
  release(t);
  return count;
}

int main(int argc, char **argv) {
  if (argc != 2) {
    puts("usage: binarytrees SIZE");
    return 1;
  }
  int n = atoi(argv[1]);
  int top = n < 6 ? 6 : n;
  long total = check_and_release(make(top + 1));
  Tree *long_lived = make(top);
  for (int depth = 4; depth <= top; depth += 2) {
    long iterations = 1L << (top - depth + 4);
    for (long i = 0; i < iterations; i++)
      total += check_and_release(make(depth));
  }
  total += check_and_release(long_lived);
  printf("%ld\n", total);
  return 0;
}
