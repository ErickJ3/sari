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
static sr_result_text_shapes__outcome sr_host_fetch(sr_in_bytes key) {
  sr_result_text_shapes__outcome out = {.tag = SR_FOREIGN_ERR};
#define SR_TEST_KEY(k) (key.len == strlen(k) && !memcmp(key.data, k, key.len))
  if (SR_TEST_KEY("ok") || SR_TEST_KEY("bad")) {
    out.tag = SR_FOREIGN_OK;
    out.ok = sr_test_copy(SR_TEST_KEY("ok") ? "fine" : "\xff");
  } else if (SR_TEST_KEY("gone")) {
    out.err.tag = SR_SHAPES__OUTCOME_GONE;
  } else if (SR_TEST_KEY("code")) {
    out.err.tag = SR_SHAPES__OUTCOME_CODE;
    out.err.c_code = INT64_MIN;
  } else if (SR_TEST_KEY("note") || SR_TEST_KEY("badnote")) {
    out.err.tag = SR_SHAPES__OUTCOME_NOTE;
    out.err.c_note = sr_test_copy(SR_TEST_KEY("note") ? "why" : "\xc3");
  } else if (SR_TEST_KEY("blob")) {
    out.err.tag = SR_SHAPES__OUTCOME_BLOB;
    sr_owned_text blob = sr_test_copy("a\377");
    out.err.c_blob = (sr_owned_bytes){(unsigned char *)blob.data, blob.len};
  } else if (SR_TEST_KEY("tag")) {
    out.tag = 7;
    out.ok = sr_test_copy("ok");
    out.err.c_note = sr_test_copy("note");
  } else if (SR_TEST_KEY("case")) {
    out.err.tag = 9;
    out.err.c_note = sr_test_copy("note");
  } else if (SR_TEST_KEY("oom")) {
    out.err.tag = SR_SHAPES__OUTCOME_NOTE;
    out.err.c_note = (sr_owned_text){NULL, 1};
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

static sr_vector_int sr_host_range(int64_t n) {
  if (n <= 0) return (sr_vector_int){0};
  if ((uint64_t)n > SIZE_MAX / sizeof(int64_t)) return (sr_vector_int){NULL, 1};
  int64_t *data = malloc((size_t)n * sizeof *data);
  if (data)
    for (int64_t i = 0; i < n; i++) data[i] = i;
  return (sr_vector_int){data, (size_t)n};
}

#ifdef CAML_NAME_SPACE
static int fail_copy;

static value sr_test_copy_string(mlsize_t len, const char *data) {
  if (fail_copy && !--fail_copy) {
    caml_raise_out_of_memory();
  }
  return caml_alloc_initialized_string(len, data);
}
#define caml_alloc_initialized_string sr_test_copy_string
#endif

static sr_result_vector_text_shapes__outcome sr_host_words(int64_t key) {
#ifdef CAML_NAME_SPACE
  fail_copy = key == 5;
#endif
  sr_owned_text *words = malloc(3 * sizeof *words + 5);
  if (!words) return (sr_result_vector_text_shapes__outcome){.ok = {NULL, 1}};
  char *text = (char *)(words + 3);
  memcpy(text, "a\0b\xc3\xa9", 5);
  words[0] = (sr_owned_text){text, 3};
  words[1] = (sr_owned_text){NULL, key == 2 ? 1 : 0};
  words[2] = (sr_owned_text){text + 3, key == 1 ? 1 : 2};
  return (sr_result_vector_text_shapes__outcome){
      .tag = key == 3 ? 9 : SR_FOREIGN_OK, .ok = {words, key == 4 ? SIZE_MAX : 3}};
}

static sr_tuple_int_float_bool_text_bytes_int sr_host_product(int64_t key) {
  sr_owned_text bytes = sr_test_copy("b\377");
  return (sr_tuple_int_float_bool_text_bytes_int){
      INT64_MIN, -0.0, 1, key == 2 ? (sr_owned_text){NULL, 1}
                                 : sr_test_copy(key == 1 ? "\377" : "hi"),
      {(unsigned char *)bytes.data, bytes.len}, INT64_MAX};
}

static sr_vector_shapes__outcome sr_host_batch(int64_t key, sr_in_texts texts) {
#ifdef CAML_NAME_SPACE
  fail_copy = key == 5;
#endif
  size_t n = texts.len;
  if (!n) return (sr_vector_shapes__outcome){0};
  sr_shapes__outcome *items = malloc(n * sizeof *items);
  if (!items) return (sr_vector_shapes__outcome){NULL, n};
  for (size_t i = 0; i < n; i++) {
    sr_in_text text = texts.data[i];
    char *data = malloc(text.len + 1);
    if (data) memcpy(data, text.data, text.len);
    items[i] = (sr_shapes__outcome){
        .tag = SR_SHAPES__OUTCOME_FOUND,
        .c_found = {.f_index = (int64_t)i, .f_text = {data, text.len}}};
  }
  if (key == 1) items[n / 2].tag = 99;
  if (key == 2) {
    free(items[n / 2].c_found.f_text.data);
    items[n / 2].c_found.f_text = (sr_owned_text){NULL, 1};
  }
  return (sr_vector_shapes__outcome){items, n};
}

#include <assert.h>
#include <math.h>

static void sr_test_equal(sr_in_text text, const char *s) {
  assert(text.len == strlen(s) && !memcmp(text.data, s, text.len));
}

static sr_result_shapes__finished_shapes__outcome
sr_host_run(int64_t key, sr_in_shapes__command c) {
  int full = key != 0;
  sr_test_equal(c.f_program, "no-spawn");
  assert(c.f_arguments.len == (key == 1 ? 10000 : 0));
  for (size_t i = 0; i < c.f_arguments.len; i++) {
    char arg[32];
    snprintf(arg, sizeof arg, "%zu", i);
    sr_test_equal(c.f_arguments.data[i], arg);
  }
  if (full) {
    assert(c.f_directory.data);
    sr_test_equal(c.f_directory, key == 2 ? "" : "dir");
    assert(c.f_environment.tag == SR_IN_SHAPES__ENVIRONMENT_ONLY);
    sr_in_shapes__variables vars = c.f_environment.c_only;
    assert(vars.f_names.len == 2 && vars.f_values.len == 2);
    sr_test_equal(vars.f_names.data[0], "X");
    sr_test_equal(vars.f_names.data[1], "Y");
    sr_test_equal(vars.f_values.data[0], "");
    sr_test_equal(vars.f_values.data[1], "\xc3\xa9");
    assert(c.f_deadline.tag == SR_FOREIGN_JUST && c.f_deadline.value == -57);
  } else {
    assert(!c.f_directory.data && c.f_environment.tag == SR_IN_SHAPES__ENVIRONMENT_INHERIT);
    assert(c.f_deadline.tag == SR_FOREIGN_NOTHING);
  }
  assert(c.f_limit == 42 && c.f_signal == full);
  assert(c.f_stdout.tag == (full ? SR_IN_SHAPES__OUTPUT_DISCARD : SR_IN_SHAPES__OUTPUT_CAPTURE));
  assert(c.f_stderr.tag == (full ? SR_IN_SHAPES__OUTPUT_CAPTURE : SR_IN_SHAPES__OUTPUT_DISCARD));
  assert(c.f_marker == 0 && signbit(c.f_marker));
  sr_in_shapes__usage u = c.f_usage;
  assert(u.f_wall == INT64_MIN && u.f_user == 12 && u.f_system == -13 &&
         u.f_peak_bytes == INT64_MAX && u.f_minor_faults == 15 &&
         u.f_major_faults == 16 && u.f_voluntary_switches == 17 &&
         u.f_involuntary_switches == 18);
  sr_result_shapes__finished_shapes__outcome out = {0};
  sr_shapes__finished *f = &out.ok;
  f->f_ending = c.f_signal
      ? (sr_shapes__ending){.tag = SR_SHAPES__ENDING_SIGNALED, .c_signaled = c.f_deadline.value}
      : (sr_shapes__ending){.tag = SR_SHAPES__ENDING_EXITED, .c_exited = c.f_limit};
  f->f_stdout = sr_host_join((sr_in_text){"", 0}, c.f_input);
  f->f_stderr = sr_host_join((sr_in_text){"err", 3}, (sr_in_bytes){(const unsigned char *)"!", 1});
  f->f_truncated = c.f_stdout.tag == SR_IN_SHAPES__OUTPUT_DISCARD;
  f->f_timed_out = c.f_stderr.tag == SR_IN_SHAPES__OUTPUT_DISCARD;
  f->f_usage = (sr_shapes__usage){u.f_wall, u.f_user, u.f_system, u.f_peak_bytes,
      u.f_minor_faults, u.f_major_faults, u.f_voluntary_switches, u.f_involuntary_switches};
  f->f_echo.f_marker = c.f_marker;
  f->f_echo.f_program = sr_host_find((sr_in_bytes){(const unsigned char *)c.f_program.data, c.f_program.len});
  if (key == 0) assert(!c.f_extra.data);
  else assert(c.f_extra.data && c.f_extra.len == (key == 2 ? 0 : 3) &&
              !memcmp(c.f_extra.data, "m\0b", c.f_extra.len));
  f->f_echo.f_extra = c.f_extra.data
      ? sr_host_join((sr_in_text){"just:", 5}, c.f_extra)
      : sr_host_join((sr_in_text){"nothing", 7}, (sr_in_bytes){NULL, 0});
  sr_in_shapes__kind k = c.f_kind;
  sr_shapes__kind *kind = &f->f_echo.f_kind;
  switch (k.tag) {
  case SR_IN_SHAPES__KIND_TAG:
    assert(key == 7 && k.c_tag == -9);
    *kind = (sr_shapes__kind){.tag = SR_SHAPES__KIND_TAG, .c_tag = k.c_tag};
    break;
  case SR_IN_SHAPES__KIND_INT:
    assert(key == 0);
    kind->tag = SR_SHAPES__KIND_INT;
    break;
  case SR_IN_SHAPES__KIND_CASE:
    assert(key != 0 && key != 1 && key != 7 && key != 8);
    sr_test_equal(k.c_case, key == 2 ? "" : "case");
    kind->tag = SR_SHAPES__KIND_CASE;
    kind->c_case = sr_host_find((sr_in_bytes){(const unsigned char *)k.c_case.data, k.c_case.len});
    break;
  case SR_IN_SHAPES__KIND_DEFAULT:
    assert(key == 8);
    kind->tag = SR_SHAPES__KIND_DEFAULT;
    break;
  case SR_IN_SHAPES__KIND_STRUCT:
    assert(key == 1 && k.c_struct.len == 3 && !memcmp(k.c_struct.data, "s\0t", 3));
    kind->tag = SR_SHAPES__KIND_STRUCT;
    kind->c_struct = sr_host_join((sr_in_text){"", 0}, k.c_struct);
    break;
  default:
    assert(0);
  }
  if (key == 3 && f->f_echo.f_program.data) f->f_echo.f_program.data[0] = '\xff';
  if (key == 4) f->f_ending.tag = 99;
#ifdef CAML_NAME_SPACE
  if (key == 5) fail_copy = 3;
#endif
  if (key == 6) {
    out.tag = SR_FOREIGN_ERR;
    out.err.tag = SR_SHAPES__OUTCOME_NOTE;
    out.err.c_note = sr_test_copy("failed");
  }
  return out;
}
