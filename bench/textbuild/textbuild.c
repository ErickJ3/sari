#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void *check(void *p) {
  if (!p) {
    perror("malloc");
    exit(1);
  }
  return p;
}

static void piece(long i, char *out, size_t size) {
  snprintf(out, size, "%ld%ld", i % 1000, i % 997);
}

static char *appended(long i, int k) {
  char *line = check(calloc(1, 1));
  size_t length = 0;
  for (; k > 0; i++, k--) {
    char p[32];
    piece(i, p, sizeof p);
    size_t n = strlen(p);
    line = check(realloc(line, length + n + 2));
    memcpy(line + length, p, n);
    length += n;
    line[length++] = ',';
    line[length] = '\0';
  }
  return line;
}

static char *interpolated(long i, int k) {
  char *line = check(calloc(1, 1));
  for (; k > 0; i++, k--) {
    char p[32];
    piece(i, p, sizeof p);
    size_t size = strlen(line) + strlen(p) + 2;
    char *next = check(malloc(size));
    snprintf(next, size, "%s%s,", line, p);
    free(line);
    line = next;
  }
  return line;
}

static long values(long i, int k) {
  long total = 0;
  for (; k > 0; i++, k--) {
    char p[32];
    piece(i, p, sizeof p);
    total += strtol(p, NULL, 10);
  }
  return total;
}

int main(int argc, char **argv) {
  if (argc != 2) {
    puts("usage: textbuild SIZE");
    return 1;
  }
  long n = atol(argv[1]);
  long total = 0;
  for (; n > 0; n--) {
    char *a = appended(n, 100), *b = interpolated(n, 100);
    total += strcmp(a, b) == 0;
    free(a);
    free(b);
    total += values(n, 100);
  }
  printf("%ld\n", total);
  return 0;
}
