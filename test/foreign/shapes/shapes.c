/* Adapters over borrowed text and bytes that return owned buffers. */
#include <stdlib.h>
#include <string.h>

/* The text, then the bytes. */
static sr_owned_bytes sr_host_join(sr_in_text text, sr_in_bytes bytes) {
  size_t len = text.len + bytes.len;
  unsigned char *data = len ? malloc(len) : NULL;
  if (len && !data) return (sr_owned_bytes){NULL, len};
  if (len) {
    memcpy(data, text.data, text.len);
    memcpy(data + text.len, bytes.data, bytes.len);
  }
  return (sr_owned_bytes){data, len};
}

/* Nothing for "none", NULL with a length for "oom", the bytes as text
   otherwise, so "\xff" is a defect. */
static sr_owned_text sr_host_find(sr_in_bytes key) {
  if (key.len == 4 && !memcmp(key.data, "none", 4))
    return (sr_owned_text){NULL, 0};
  if (key.len == 3 && !memcmp(key.data, "oom", 3))
    return (sr_owned_text){NULL, 1};
  char *data = malloc(key.len ? key.len : 1);
  if (!data) return (sr_owned_text){NULL, 1};
  memcpy(data, key.data, key.len);
  return (sr_owned_text){data, key.len};
}

/* The zero bytes in both. */
static int64_t sr_host_zeros(sr_in_text text, sr_in_bytes bytes) {
  int64_t zeros = 0;
  for (size_t i = 0; i < text.len; i++) zeros += !text.data[i];
  for (size_t i = 0; i < bytes.len; i++) zeros += !bytes.data[i];
  return zeros;
}

static sr_owned_text sr_test_copy(const char *text) {
  size_t len = strlen(text);
  char *data = malloc(len ? len : 1);
  if (data) memcpy(data, text, len);
  return (sr_owned_text){data, len};
}

/* A result for each key; "tag" and "case" hold buffers under a tag that
   is not one of the type's, "oom" a buffer that could not be allocated. */
static sr_result_text_shapes_outcome sr_host_fetch(sr_in_bytes key) {
  sr_result_text_shapes_outcome out = {.tag = SR_FOREIGN_ERR};
#define SR_TEST_KEY(k) (key.len == strlen(k) && !memcmp(key.data, k, key.len))
  if (SR_TEST_KEY("ok") || SR_TEST_KEY("bad")) {
    out.tag = SR_FOREIGN_OK;
    out.ok = sr_test_copy(SR_TEST_KEY("ok") ? "fine" : "\xff");
  } else if (SR_TEST_KEY("gone")) {
    out.err.tag = SR_SHAPES_OUTCOME_GONE;
  } else if (SR_TEST_KEY("code")) {
    out.err.tag = SR_SHAPES_OUTCOME_CODE;
    out.err.code = INT64_MIN;
  } else if (SR_TEST_KEY("note") || SR_TEST_KEY("badnote")) {
    out.err.tag = SR_SHAPES_OUTCOME_NOTE;
    out.err.note = sr_test_copy(SR_TEST_KEY("note") ? "why" : "\xc3");
  } else if (SR_TEST_KEY("blob")) {
    out.err.tag = SR_SHAPES_OUTCOME_BLOB;
    sr_owned_text blob = sr_test_copy("a\377");
    out.err.blob = (sr_owned_bytes){(unsigned char *)blob.data, blob.len};
  } else if (SR_TEST_KEY("tag")) {
    out.tag = 7;
    out.ok = sr_test_copy("ok");
    out.err.note = sr_test_copy("note");
  } else if (SR_TEST_KEY("case")) {
    out.err.tag = 9;
    out.err.note = sr_test_copy("note");
  } else if (SR_TEST_KEY("oom")) {
    out.err.tag = SR_SHAPES_OUTCOME_NOTE;
    out.err.note = (sr_owned_text){NULL, 1};
  }
#undef SR_TEST_KEY
  return out;
}

#ifdef CAML_NAME_SPACE
/* The blocks that count.h counts, for the interpreter's test. */
value sari_test_blocks(value unit) {
  (void)unit;
  return Val_long(sr_test_blocks);
}
#endif
