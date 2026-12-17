#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

/* Partial solutions share their tails, as in the functional version, so a
   cell is freed only when its last reference goes. */

typedef struct Cell {
  long refs;
  void *head;
  struct Cell *tail;
} Cell;

static Cell *push(void *head, Cell *tail) {
  Cell *c = malloc(sizeof *c);
  if (!c) {
    perror("malloc");
    exit(1);
  }
  c->refs = 1;
  c->head = head;
  c->tail = tail;
  return c;
}

static Cell *share(Cell *c) {
  if (c) c->refs++;
  return c;
}

static void release_queens(Cell *c) {
  while (c && --c->refs == 0) {
    Cell *tail = c->tail;
    free(c);
    c = tail;
  }
}

static void release_solutions(Cell *c) {
  while (c) {
    Cell *tail = c->tail;
    release_queens(c->head);
    free(c);
    c = tail;
  }
}

static long queen_of(const Cell *c) { return (long)(size_t)c->head; }

static bool safe(long queen, long diag, const Cell *xs) {
  for (; xs; xs = xs->tail, diag++) {
    long q = queen_of(xs);
    if (queen == q || queen == q + diag || queen == q - diag) return false;
  }
  return true;
}

static Cell *append_safe(long queen, Cell *xs, Cell *xss) {
  for (; queen > 0; queen--)
    if (safe(queen, 1, xs))
      xss = push(push((void *)(size_t)queen, share(xs)), xss);
  return xss;
}

static Cell *extend(long n, Cell *xss) {
  Cell *acc = NULL;
  while (xss) {
    Cell *rest = xss->tail;
    acc = append_safe(n, xss->head, acc);
    release_queens(xss->head);
    free(xss);
    xss = rest;
  }
  return acc;
}

static Cell *find_solutions(long n, long queen) {
  if (queen == 0) return push(NULL, NULL);
  return extend(n, find_solutions(n, queen - 1));
}

static long length(const Cell *c) {
  long total = 0;
  for (; c; c = c->tail) total++;
  return total;
}

int main(int argc, char **argv) {
  if (argc != 2) {
    puts("usage: nqueens SIZE");
    return 1;
  }
  long n = atol(argv[1]);
  Cell *solutions = find_solutions(n, n);
  printf("%ld\n", length(solutions));
  release_solutions(solutions);
  return 0;
}
