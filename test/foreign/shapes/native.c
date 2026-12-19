/* Calls the native wrappers of the fixture, pasted after the runtime of a
   built program. count.h counts only the adapters' buffers, which the
   wrappers must all free. */
#include "count.h"
#include "wrappers.c"

static V sr_test_bytes(const char *data, size_t len) {
  V bytes = sr_text_of(data, len);
  ((sr_header *)bytes)->tag = SR_BYTES;
  return bytes;
}

static void sr_test_print(const char *label, V value) {
  printf("%s: ", label);
  if (value == SR_ENUM(SR_TAG_NOTHING)) printf("Nothing");
  else {
    if (sr_tag(value) == SR_TAG_JUST) {
      printf("Just ");
      value = SR_F(value, 0);
    }
    printf("%s \"", sr_tag(value) == SR_BYTES ? "bytes" : "text");
    for (int64_t i = 0; i < sr_txt(value)->len; i++) {
      unsigned char c = (unsigned char)sr_txt(value)->bytes[i];
      if (c >= 32 && c < 127) putchar(c);
      else printf("\\x%02x", c);
    }
    putchar('"');
  }
  putchar('\n');
  fflush(stdout);
}

static void sr_test_text(V value) {
  putchar('"');
  for (int64_t i = 0; i < sr_txt(value)->len; i++) {
    unsigned char c = (unsigned char)sr_txt(value)->bytes[i];
    if (c >= 32 && c < 127) putchar(c);
    else printf("\\x%02x", c);
  }
  putchar('"');
}

/* Ok text, or Err with an Outcome: Gone, Code Int, Note Text, Blob Bytes. */
static void sr_test_fetch(const char *key) {
  V k = sr_test_bytes(key, strlen(key));
  V result = sr_foreign_sr_host_fetch(k);
  sr_drop(k);
  printf("fetch %s: ", key);
  if (sr_tag(result) == SR_TAG_OK) {
    printf("Ok ");
    sr_test_text(SR_F(result, 0));
  } else {
    V outcome = SR_F(result, 0);
    printf("Err ");
    if (outcome == SR_ENUM(0)) printf("Gone");
    else if (sr_tag(outcome) == 1)
      printf("Code %lld", (long long)sr_int(SR_F(outcome, 0)));
    else {
      printf(sr_tag(outcome) == 2 ? "Note text " : "Blob bytes ");
      sr_test_text(SR_F(outcome, 0));
    }
  }
  putchar('\n');
  fflush(stdout);
  sr_drop(result);
}

static void sr_test_call(const char *label, V result) {
  sr_test_print(label, result);
  sr_drop(result);
}

#include <assert.h>

static void sr_test_flat(int key) {
  V k = sr_mkint(key);
  V product = sr_foreign_sr_host_product(sr_mkint(key >= 5 ? key - 4 : 0));
  assert(sr_int(SR_F(product, 0)) == INT64_MIN);
  assert(signbit(sr_double(SR_F(product, 1))));
  assert(SR_F(product, 2) == SR_TRUE);
  assert(!memcmp(sr_txt(SR_F(product, 3))->bytes, "hi", 2));
  assert(sr_tag(SR_F(product, 4)) == SR_BYTES);
  assert(!memcmp(sr_txt(SR_F(product, 4))->bytes, "b\377", 2));
  assert(sr_int(SR_F(product, 5)) == INT64_MAX);
  sr_drop(product);
  V words = sr_foreign_sr_host_words(k);
  assert(sr_tag(words) == SR_TAG_OK);
  V list = SR_F(words, 0);
  assert(sr_txt(SR_F(list, 0))->len == 3);
  assert(!memcmp(sr_txt(SR_F(list, 0))->bytes, "a\0b", 3));
  list = SR_F(list, 1);
  assert(sr_txt(SR_F(list, 0))->len == 0);
  list = SR_F(list, 1);
  assert(!memcmp(sr_txt(SR_F(list, 0))->bytes, "\xc3\xa9", 2));
  assert(SR_F(list, 1) == SR_NIL);
  sr_drop(words);
}

static V sr_test_kind(int key) {
  switch (key) {
  case 0: return SR_ENUM(1);
  case 1: return sr_unary(4, sr_test_bytes("s\0t", 3));
  case 2: return sr_unary(2, sr_text_of("", 0));
  case 7: return sr_unary(0, sr_mkint(-9));
  case 8: return SR_ENUM(3);
  default: return sr_unary(2, sr_text_of("case", 4));
  }
}

static void sr_test_command(int key) {
  int full = key != 0;
  V c = sr_con(0, 0, 14);
  SR_F(c, 0) = sr_text_of("no-spawn", 8);
  V args = SR_NIL;
  if (key == 1) {
    for (int i = 9999; i >= 0; i--) {
      char arg[32];
      int len = snprintf(arg, sizeof arg, "%d", i);
      args = sr_cons(0, sr_text_of(arg, len), args);
    }
  }
  SR_F(c, 1) = args;
  SR_F(c, 2) = full ? sr_just(sr_text_of("dir", key == 2 ? 0 : 3)) : SR_ENUM(SR_TAG_NOTHING);
  if (full) {
    V vars = sr_con(0, 0, 2);
    SR_F(vars, 0) = sr_cons(0, sr_text_of("X", 1), sr_cons(0, sr_text_of("Y", 1), SR_NIL));
    SR_F(vars, 1) = sr_cons(0, sr_text_of("", 0), sr_cons(0, sr_text_of("\xc3\xa9", 2), SR_NIL));
    SR_F(c, 3) = sr_unary(1, vars);
  } else SR_F(c, 3) = SR_ENUM(0);
  static char large[1048577] = {'a', 0, '\xff', [1048576] = 'z'};
  size_t n = key == 1 ? sizeof large : full ? 3 : 0;
  SR_F(c, 4) = sr_test_bytes(large, n);
  SR_F(c, 5) = sr_mkint(42);
  SR_F(c, 6) = full ? sr_just(sr_mkint(-57)) : SR_ENUM(SR_TAG_NOTHING);
  SR_F(c, 7) = SR_ENUM(full);
  SR_F(c, 8) = SR_ENUM(!full);
  int64_t usage[] = {INT64_MIN, 12, -13, INT64_MAX, 15, 16, 17, 18};
  SR_F(c, 9) = sr_con(0, 0, 8);
  for (int i = 0; i < 8; i++) SR_F(SR_F(c, 9), i) = sr_mkint(usage[i]);
  SR_F(c, 10) = sr_mkfloat(-0.0);
  SR_F(c, 11) = SR_BOOL(full);
  SR_F(c, 12) = full ? sr_just(sr_test_bytes("m\0b", key == 2 ? 0 : 3)) : SR_ENUM(SR_TAG_NOTHING);
  SR_F(c, 13) = sr_test_kind(key);
  V r = sr_foreign_sr_host_run(sr_mkint(key), c);
  sr_drop(c);
  V f = SR_F(r, 0);
  if (key == 6) {
    assert(sr_tag(r) == SR_TAG_ERR && sr_tag(f) == 2);
    assert(!memcmp(sr_txt(SR_F(f, 0))->bytes, "failed", 6));
  } else {
    assert(sr_tag(r) == SR_TAG_OK && sr_tag(SR_F(f, 0)) == full);
    assert(sr_int(SR_F(SR_F(f, 0), 0)) == (full ? -57 : 42));
    assert(sr_tag(SR_F(f, 1)) == SR_BYTES && (size_t)sr_txt(SR_F(f, 1))->len == n);
    assert(!memcmp(sr_txt(SR_F(f, 1))->bytes, large, n));
    assert(sr_tag(SR_F(f, 2)) == SR_BYTES && sr_txt(SR_F(f, 2))->len == 4);
    assert(!memcmp(sr_txt(SR_F(f, 2))->bytes, "err!", 4));
    assert(SR_F(f, 3) == SR_BOOL(full) && SR_F(f, 4) == SR_BOOL(!full));
    for (int i = 0; i < 8; i++) assert(sr_int(SR_F(SR_F(f, 5), i)) == usage[i]);
    V echo = SR_F(f, 6);
    assert(!memcmp(sr_txt(SR_F(echo, 0))->bytes, "no-spawn", 8));
    assert(sr_double(SR_F(echo, 1)) == 0 && signbit(sr_double(SR_F(echo, 1))));
    V extra = !full ? sr_test_bytes("nothing", 7) : sr_test_bytes("just:m\0b", key == 2 ? 5 : 8);
    V kind = sr_test_kind(key);
    assert(sr_eq(SR_F(echo, 2), extra) && sr_eq(SR_F(echo, 3), kind));
    sr_drop(extra);
    sr_drop(kind);
  }
  sr_drop(r);
}

int main(int argc, char **argv) {
  if (argc == 3 && !strcmp(argv[1], "command")) {
    int key = atoi(argv[2]);
    for (int i = 0; i < (key == 1 ? 1 : 1000); i++) sr_test_command(key);
    assert(sr_live == 0);
    return 0;
  }
  if (argc == 3 && !strcmp(argv[1], "batch")) {
    V key = sr_mkint(atoi(argv[2]));
    assert(sr_foreign_sr_host_batch(key, SR_NIL) == SR_NIL);
    V urls = sr_cons(0, sr_text_of("a\0b", 3),
                     sr_cons(0, sr_text_of("", 0),
                             sr_cons(0, sr_text_of("z", 1), SR_NIL)));
    for (int i = 0; i < 1000; i++) {
      V batch = sr_foreign_sr_host_batch(key, urls);
      V l = batch;
      int index = 0;
      for (V u = urls; u != SR_NIL; u = SR_F(u, 1)) {
        V found = SR_F(l, 0);
        assert(sr_tag(found) == 4);
        V entry = SR_F(found, 0);
        assert(sr_int(SR_F(entry, 0)) == index++);
        assert(sr_text_order(SR_F(entry, 1), SR_F(u, 0)) == 0);
        l = SR_F(l, 1);
      }
      assert(l == SR_NIL);
      sr_drop(batch);
    }
    sr_drop(urls);
    return 0;
  }
  if (argc == 3 && !strcmp(argv[1], "flat")) {
    for (int i = 0; i < 1000; i++) sr_test_flat(atoi(argv[2]));
    assert(sr_foreign_sr_host_range(sr_mkint(0)) == SR_NIL);
    V range = sr_foreign_sr_host_range(sr_mkint(100000));
    int n = 0;
    for (V cell = range; cell != SR_NIL; cell = SR_F(cell, 1))
      assert(sr_int(SR_F(cell, 0)) == n++);
    assert(n == 100000);
    sr_drop(range);
    return 0;
  }
  if (argc > 2 && !strcmp(argv[1], "fetch")) {
    for (int i = 2; i < argc; i++) sr_test_fetch(argv[i]);
    return 0;
  }
  V ab = sr_text_of("ab", 2), empty = sr_text_of("", 0);
  V nul = sr_test_bytes("c\0d", 3), none = sr_test_bytes("none", 4);
  V e = sr_test_bytes("\xc3\xa9", 2), nothing = sr_test_bytes("", 0);
  if (argc > 1) {
    V key = sr_test_bytes(argv[1], strlen(argv[1]));
    sr_test_call(argv[1], sr_foreign_sr_host_find(key));
    sr_drop(key);
  }
  sr_test_call("join ab c\\0d", sr_foreign_sr_host_join(ab, nul));
  sr_test_call("join empty", sr_foreign_sr_host_join(empty, nothing));
  sr_test_call("find e", sr_foreign_sr_host_find(e));
  sr_test_call("find empty", sr_foreign_sr_host_find(nothing));
  sr_test_call("find none", sr_foreign_sr_host_find(none));
  V zero = sr_text_of("a\0b", 3);
  printf("zeros: %lld\n", (long long)sr_int(sr_foreign_sr_host_zeros(zero, nul)));
  sr_drop(zero);
  sr_test_print("arguments kept", ab);
  sr_drop(ab); sr_drop(empty); sr_drop(nul); sr_drop(none); sr_drop(e);
  sr_drop(nothing);
  return 0;
}
