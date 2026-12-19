/* Counts the blocks taken from malloc and not yet freed, reported at exit
   unless SR_TEST_SILENT is defined, and fails every allocation of
   FAIL_SIZE bytes. */
#include <stdio.h>
#include <stdlib.h>

static long sr_test_blocks;

static void sr_test_report(void) {
  fprintf(stderr, "blocks: %ld\n", sr_test_blocks);
}

static void *sr_test_malloc(size_t size) {
  static int started;
#ifdef SR_TEST_SILENT
  started = 1;
#endif
  if (!started) {
    started = 1;
    atexit(sr_test_report);
  }
  const char *fail = getenv("FAIL_SIZE");
  if (fail && (size_t)atol(fail) == size) return NULL;
  void *p = malloc(size);
  if (p) sr_test_blocks++;
  return p;
}

static void sr_test_free(void *p) {
  if (p) sr_test_blocks--;
  free(p);
}

static inline void *sr_test_realloc(void *p, size_t size) {
  if (p && getenv("FAIL_GROW")) return NULL;
  return realloc(p, size);
}

#define realloc sr_test_realloc
#define malloc sr_test_malloc
#define free sr_test_free
