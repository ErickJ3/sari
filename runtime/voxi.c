/* Runtime of programs built by `voxi build`. The compiler pastes this file
   into the C file of each program, after the #defines that give the tags of
   the standard constructors (VX_TAG_*) and VX_MAX_ARGS, and before the
   program itself.

   A value is one machine word:

     ...xxxxxxx1   Int that fits in 63 bits, shifted left by one
     ...tttttt10   constructor without arguments, tag t (also (), [] )
     ...xxxxx000   pointer to a heap object
     .......100   VX_TAILCALL, never a value

   A heap object starts with a header. Its reference count is 0 for a
   static object, which is never counted or freed. */

#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

#ifndef O_CLOEXEC
#define O_CLOEXEC 0
#endif

typedef uintptr_t V;

_Static_assert(sizeof(V) == 8, "voxi needs a 64-bit target");

typedef struct {
  int32_t rc;
  uint8_t kind;
  uint32_t tag;
  uint32_t count;
} vx_header;

_Static_assert(sizeof(vx_header) == 16, "fields must stay 8-byte aligned");

enum { VX_CON, VX_BOXED_INT, VX_FLOAT, VX_TEXT, VX_CLOSURE };

/* Constructors, records, tuples, list cells (head, tail), handlers and
   dictionaries: [count] fields. */
typedef struct {
  vx_header h;
  V f[];
} vx_obj;

typedef struct {
  vx_header h;
  int64_t i;
} vx_boxed_int;

typedef struct {
  vx_header h;
  double d;
} vx_float;

typedef struct {
  vx_header h;
  int64_t len;
  const char *bytes;
} vx_text;

typedef V (*vx_code)(V self, V *args);

/* A closure owns [count] captured values. Arity 0 is a thunk, run where it
   is read from a handler or a dictionary. */
typedef struct {
  vx_header h;
  vx_code code;
  int64_t arity;
  V free[];
} vx_closure;

#define VX_STATIC(kind) {0, kind, 0, 0}
#define VX_INT_IMM(n) ((V)(((uint64_t)(n) << 1) | 1))
#define VX_ENUM(t) ((V)(((uintptr_t)(t) << 2) | 2))
#define VX_UNIT VX_ENUM(0)
#define VX_NIL VX_ENUM(0)
#define VX_TAILCALL ((V)4)
#define VX_TRUE VX_ENUM(VX_TAG_TRUE)
#define VX_FALSE VX_ENUM(VX_TAG_FALSE)
#define VX_BOOL(c) ((c) ? VX_TRUE : VX_FALSE)
#define VX_F(v, i) (((vx_obj *)(v))->f[i])
#define VX_FREE(v, i) (((vx_closure *)(v))->free[i])

static inline int vx_is_ptr(V v) { return (v & 7) == 0; }

/* Every generated function and recursive runtime routine checks the stack
   on entry: below [vx_stack_limit] it reports the overflow. */
static uintptr_t vx_stack_limit;
static void vx_stack_overflow(void);
#define VX_CHECK_STACK()                                                       \
  do {                                                                         \
    if ((uintptr_t)__builtin_frame_address(0) < vx_stack_limit)               \
      vx_stack_overflow();                                                     \
  } while (0)

static inline int vx_tag(V v) {
  return (v & 3) == 2 ? (int)(v >> 2) : ((vx_header *)v)->tag;
}

static char vx_out[1 << 16];
static size_t vx_out_len;

static void vx_write_all(int fd, const char *bytes, size_t len) {
  while (len > 0) {
    ssize_t written = write(fd, bytes, len);
    if (written < 0) {
      if (errno == EINTR) continue;
      return;
    }
    bytes += written;
    len -= (size_t)written;
  }
}

static void vx_flush(void) {
  vx_write_all(1, vx_out, vx_out_len);
  vx_out_len = 0;
}

static void vx_output(const char *bytes, size_t len) {
  if (vx_out_len + len > sizeof vx_out) vx_flush();
  if (len > sizeof vx_out)
    vx_write_all(1, bytes, len);
  else {
    memcpy(vx_out + vx_out_len, bytes, len);
    vx_out_len += len;
  }
}

static void vx_abort(const char *message) {
  vx_flush();
  vx_write_all(2, message, strlen(message));
  exit(2);
}

static void vx_stack_overflow(void) { vx_abort("voxi: stack overflow\n"); }

static V vx_unreachable(void) {
  vx_flush();
  const char *message = "voxi: internal error: no case matches\n";
  vx_write_all(2, message, strlen(message));
  abort();
}

#ifdef VX_DEBUG
static int64_t vx_live, vx_allocated, vx_reused;
#define VX_COUNT(statement) statement
#else
#define VX_COUNT(statement)
#endif

static void *vx_malloc(size_t size) {
  void *p = malloc(size);
  if (!p) vx_abort("voxi: out of memory\n");
  VX_COUNT(vx_live++; vx_allocated++);
  return p;
}

static void vx_release(void *p) {
  VX_COUNT(vx_live--);
  free(p);
}

static void *vx_alloc(size_t size, int kind, int count, int tag) {
  vx_header *h = vx_malloc(size);
  h->rc = 1;
  h->kind = (uint8_t)kind;
  h->count = (uint32_t)count;
  h->tag = (uint32_t)tag;
  return h;
}

/* Freeing walks an explicit stack, so a long list does not deepen the C
   stack. */
static V *vx_dead;
static size_t vx_dead_len, vx_dead_cap;

static void vx_push_dead(V v) {
  if (vx_dead_len == vx_dead_cap) {
    vx_dead_cap = vx_dead_cap ? 2 * vx_dead_cap : 256;
    vx_dead = realloc(vx_dead, vx_dead_cap * sizeof(V));
    if (!vx_dead) vx_abort("voxi: out of memory\n");
  }
  vx_dead[vx_dead_len++] = v;
}

static void vx_drop_child(V v) {
  if (!vx_is_ptr(v)) return;
  vx_header *h = (vx_header *)v;
  if (h->rc > 1)
    h->rc--;
  else if (h->rc == 1)
    vx_push_dead(v);
}

static void vx_free(V v) {
  size_t base = vx_dead_len;
  vx_push_dead(v);
  while (vx_dead_len > base) {
    V o = vx_dead[--vx_dead_len];
    vx_header *h = (vx_header *)o;
    if (h->kind == VX_CON)
      for (int i = 0; i < h->count; i++) vx_drop_child(VX_F(o, i));
    else if (h->kind == VX_CLOSURE)
      for (int i = 0; i < h->count; i++) vx_drop_child(VX_FREE(o, i));
    vx_release(h);
  }
}

static inline void vx_dup(V v) {
  if (vx_is_ptr(v)) {
    vx_header *h = (vx_header *)v;
    if (h->rc > 0) h->rc++;
  }
}

static inline void vx_drop(V v) {
  if (vx_is_ptr(v)) {
    vx_header *h = (vx_header *)v;
    if (h->rc > 1)
      h->rc--;
    else if (h->rc == 1)
      vx_free(v);
  }
}

static inline int vx_unique(V v) { return ((vx_header *)v)->rc == 1; }

/* A constructor cell the program no longer uses: when it is unique its
   fields are released and its memory comes back as a token for the next
   allocation of the same size; otherwise the token is 0. */
static V vx_reuse_token(V v) {
  vx_header *h = (vx_header *)v;
  if (h->rc != 1) {
    vx_drop(v);
    return 0;
  }
  for (int i = 0; i < h->count; i++) vx_drop(VX_F(v, i));
  return v;
}

static void vx_free_token(V token) {
  if (token) vx_release((void *)token);
}

static V vx_con(V token, int tag, int count) {
  vx_header *h;
  if (token) {
    VX_COUNT(vx_reused++);
    h = (vx_header *)token;
    h->rc = 1;
    h->kind = VX_CON;
    h->count = (uint32_t)count;
    h->tag = (uint32_t)tag;
  } else
    h = vx_alloc(sizeof(vx_obj) + count * sizeof(V), VX_CON, count, tag);
  return (V)h;
}

static V vx_closure_new(vx_code code, int arity, int count) {
  vx_closure *c =
      vx_alloc(sizeof(vx_closure) + count * sizeof(V), VX_CLOSURE, count, 0);
  c->code = code;
  c->arity = arity;
  return (V)c;
}

/* A call in tail position stores its function and arguments here
   and returns VX_TAILCALL; [vx_run] makes the pending calls until a value
   comes back, so tail calls do not grow the C stack. */

static struct {
  V fn;
  int n;
  V args[VX_MAX_ARGS];
} vx_pending;

static V vx_tail(V fn, int n, const V *args) {
  vx_pending.fn = fn;
  vx_pending.n = n;
  memcpy(vx_pending.args, args, n * sizeof(V));
  return VX_TAILCALL;
}

static V vx_apply(V f, int n, V *args);

static V vx_resume(void) {
  V args[VX_MAX_ARGS];
  int n = vx_pending.n;
  memcpy(args, vx_pending.args, n * sizeof(V));
  return vx_apply(vx_pending.fn, n, args);
}

static inline V vx_run(V r) {
  while (r == VX_TAILCALL) r = vx_resume();
  return r;
}

static V vx_pap_code(V self, V *args) {
  vx_closure *p = (vx_closure *)self;
  int given = p->h.count - 1;
  int rest = (int)p->arity;
  V f = p->free[0];
  V all[VX_MAX_ARGS];
  for (int i = 0; i < given; i++) all[i] = p->free[1 + i];
  memcpy(all + given, args, rest * sizeof(V));
  if (p->h.rc == 1)
    vx_release(p);
  else {
    vx_dup(f);
    for (int i = 0; i < given; i++) vx_dup(all[i]);
    vx_drop(self);
  }
  return vx_apply(f, given + rest, all);
}

/* Takes [f] and [args]; the result may be VX_TAILCALL. */
static V vx_apply(V f, int n, V *args) {
  VX_CHECK_STACK();
  for (;;) {
    vx_closure *c = (vx_closure *)f;
    int arity = (int)c->arity;
    if (n == arity) return c->code(f, args);
    if (n < arity) {
      V p = vx_closure_new(vx_pap_code, arity - n, n + 1);
      VX_FREE(p, 0) = f;
      memcpy(&VX_FREE(p, 1), args, n * sizeof(V));
      return p;
    }
    f = vx_run(c->code(f, args));
    args += arity;
    n -= arity;
  }
}

static V vx_call1(V f, V a) { return vx_run(vx_apply(f, 1, &a)); }

static V vx_call2(V f, V a, V b) {
  V args[2] = {a, b};
  return vx_run(vx_apply(f, 2, args));
}

/* Borrows [obj]. */
static V vx_member(V obj, int i) {
  V m = VX_F(obj, i);
  vx_dup(m);
  if (((vx_closure *)m)->arity == 0) return vx_run(vx_apply(m, 0, NULL));
  return m;
}

static V vx_compose_code(V self, V *args) {
  V first = VX_FREE(self, 0), second = VX_FREE(self, 1);
  vx_dup(first);
  vx_dup(second);
  vx_drop(self);
  V middle = vx_call1(first, args[0]);
  return vx_tail(second, 1, &middle);
}

static V vx_compose(V first, V second) {
  V c = vx_closure_new(vx_compose_code, 1, 2);
  VX_FREE(c, 0) = first;
  VX_FREE(c, 1) = second;
  return c;
}

/* Int arithmetic runs on uint64_t, so that overflow wraps without
   undefined behaviour. */

static V vx_box_int(int64_t n) {
  vx_boxed_int *b = vx_alloc(sizeof(vx_boxed_int), VX_BOXED_INT, 0, 0);
  b->i = n;
  return (V)b;
}

static inline int64_t vx_int(V v) {
  return (v & 1) ? (int64_t)((v >> 1) | (v & (UINT64_C(1) << 63)))
                 : ((vx_boxed_int *)v)->i;
}

static inline V vx_mkint(int64_t n) {
  if ((((uint64_t)n + (UINT64_C(1) << 62)) >> 63) == 0) return VX_INT_IMM(n);
  return vx_box_int(n);
}

static inline V vx_int_add(V a, V b) {
  return vx_mkint((int64_t)((uint64_t)vx_int(a) + (uint64_t)vx_int(b)));
}
static inline V vx_int_sub(V a, V b) {
  return vx_mkint((int64_t)((uint64_t)vx_int(a) - (uint64_t)vx_int(b)));
}
static inline V vx_int_mul(V a, V b) {
  return vx_mkint((int64_t)((uint64_t)vx_int(a) * (uint64_t)vx_int(b)));
}
static V vx_int_div(V a, V b) {
  int64_t x = vx_int(a), y = vx_int(b);
  if (y == 0) return VX_INT_IMM(0);
  if (y == -1) return vx_mkint((int64_t)(0 - (uint64_t)x));
  return vx_mkint(x / y);
}
static V vx_int_rem(V a, V b) {
  int64_t x = vx_int(a), y = vx_int(b);
  if (y == 0) return vx_mkint(x);
  if (y == -1) return VX_INT_IMM(0);
  return vx_mkint(x % y);
}

static inline int vx_int_order(V a, V b) {
  int64_t x = vx_int(a), y = vx_int(b);
  return (x > y) - (x < y);
}

static V vx_mkfloat(double d) {
  vx_float *f = vx_alloc(sizeof(vx_float), VX_FLOAT, 0, 0);
  f->d = d;
  return (V)f;
}

static inline double vx_double(V v) { return ((vx_float *)v)->d; }

static V vx_float_add(V a, V b) { return vx_mkfloat(vx_double(a) + vx_double(b)); }
static V vx_float_sub(V a, V b) { return vx_mkfloat(vx_double(a) - vx_double(b)); }
static V vx_float_mul(V a, V b) { return vx_mkfloat(vx_double(a) * vx_double(b)); }
static V vx_float_div(V a, V b) { return vx_mkfloat(vx_double(a) / vx_double(b)); }
static V vx_float_rem(V a, V b) {
  return vx_mkfloat(fmod(vx_double(a), vx_double(b)));
}

/* A total order: -0.0 equals 0.0, NaN equals NaN and is above all. */
static int vx_float_order(V a, V b) {
  double x = vx_double(a), y = vx_double(b);
  int nx = isnan(x), ny = isnan(y);
  if (nx || ny) return nx - ny;
  return (x > y) - (x < y);
}

static V vx_text_new(int64_t len) {
  vx_text *t = vx_alloc(sizeof(vx_text) + (size_t)len + 1, VX_TEXT, 0, 0);
  t->len = len;
  t->bytes = (const char *)(t + 1);
  ((char *)(t + 1))[len] = 0;
  return (V)t;
}

static inline vx_text *vx_txt(V v) { return (vx_text *)v; }

static V vx_text_of(const char *bytes, size_t len) {
  V t = vx_text_new((int64_t)len);
  memcpy((char *)vx_txt(t)->bytes, bytes, len);
  return t;
}

static int vx_text_order(V a, V b) {
  vx_text *x = vx_txt(a), *y = vx_txt(b);
  int64_t n = x->len < y->len ? x->len : y->len;
  int c = memcmp(x->bytes, y->bytes, (size_t)n);
  if (c != 0) return c < 0 ? -1 : 1;
  return (x->len > y->len) - (x->len < y->len);
}

static int vx_text_is(V v, const char *bytes, int64_t len) {
  return vx_txt(v)->len == len && memcmp(vx_txt(v)->bytes, bytes, len) == 0;
}

/* Borrows its parts. */
static V vx_concat(int n, const V *parts) {
  int64_t len = 0;
  for (int i = 0; i < n; i++) len += vx_txt(parts[i])->len;
  V t = vx_text_new(len);
  char *p = (char *)vx_txt(t)->bytes;
  for (int i = 0; i < n; i++) {
    memcpy(p, vx_txt(parts[i])->bytes, (size_t)vx_txt(parts[i])->len);
    p += vx_txt(parts[i])->len;
  }
  return t;
}

/* Takes both. A unique heap text on the left grows in place. */
static V vx_text_append(V a, V b) {
  vx_text *x = vx_txt(a), *y = vx_txt(b);
  if (x->h.rc == 1 && x->bytes == (const char *)(x + 1)) {
    vx_text *grown = realloc(x, sizeof(vx_text) + (size_t)(x->len + y->len) + 1);
    if (!grown) vx_abort("voxi: out of memory\n");
    VX_COUNT(vx_reused++);
    grown->bytes = (const char *)(grown + 1);
    memcpy((char *)grown->bytes + grown->len, y->bytes, (size_t)y->len);
    grown->len += y->len;
    ((char *)grown->bytes)[grown->len] = 0;
    vx_drop(b);
    return (V)grown;
  }
  V parts[2] = {a, b};
  V t = vx_concat(2, parts);
  vx_drop(a);
  vx_drop(b);
  return t;
}

static V vx_show_int(V v) {
  char buffer[24];
  int len = snprintf(buffer, sizeof buffer, "%lld", (long long)vx_int(v));
  return vx_text_of(buffer, (size_t)len);
}

/* The shortest %.{p-1}e that reads back, written in positional notation. */
static V vx_show_float(V v) {
  double x = vx_double(v);
  if (isnan(x)) return vx_text_of("nan", 3);
  if (isinf(x)) return x > 0 ? vx_text_of("inf", 3) : vx_text_of("-inf", 4);
  char e[40];
  for (int p = 1; p <= 17; p++) {
    snprintf(e, sizeof e, "%.*e", p - 1, x);
    if (p == 17 || strtod(e, NULL) == x) break;
  }
  const char *s = e;
  int negative = *s == '-';
  if (negative) s++;
  char digits[24];
  int count = 0;
  for (; *s != 'e'; s++)
    if (*s != '.') digits[count++] = *s;
  int point = 1 + atoi(s + 1);
  char out[400];
  int n = 0;
  if (negative) out[n++] = '-';
  if (point <= 0) {
    out[n++] = '0';
    out[n++] = '.';
    for (int i = 0; i < -point; i++) out[n++] = '0';
    memcpy(out + n, digits, count);
    n += count;
  } else if (point >= count) {
    memcpy(out + n, digits, count);
    n += count;
    for (int i = 0; i < point - count; i++) out[n++] = '0';
    out[n++] = '.';
    out[n++] = '0';
  } else {
    memcpy(out + n, digits, point);
    n += point;
    out[n++] = '.';
    memcpy(out + n, digits + point, count - point);
    n += count - point;
  }
  return vx_text_of(out, (size_t)n);
}

static int vx_valid_utf8(const unsigned char *s, size_t len) {
  size_t i = 0;
  while (i < len) {
    unsigned char c = s[i];
    size_t need;
    unsigned char lo = 0x80, hi = 0xBF;
    if (c < 0x80) {
      i++;
      continue;
    } else if (c >= 0xC2 && c <= 0xDF)
      need = 1;
    else if (c >= 0xE0 && c <= 0xEF) {
      need = 2;
      if (c == 0xE0) lo = 0xA0;
      if (c == 0xED) hi = 0x9F;
    } else if (c >= 0xF0 && c <= 0xF4) {
      need = 3;
      if (c == 0xF0) lo = 0x90;
      if (c == 0xF4) hi = 0x8F;
    } else
      return 0;
    if (i + need >= len) return 0;
    if (s[i + 1] < lo || s[i + 1] > hi) return 0;
    for (size_t k = 2; k <= need; k++)
      if (s[i + k] < 0x80 || s[i + k] > 0xBF) return 0;
    i += need + 1;
  }
  return 1;
}

/* Structural equality, IEEE on every Float. Borrows both. */
static int vx_eq(V a, V b) {
  VX_CHECK_STACK();
  for (;;) {
    if (!vx_is_ptr(a) || !vx_is_ptr(b)) return a == b;
    vx_header *x = (vx_header *)a, *y = (vx_header *)b;
    if (x->kind != y->kind) return 0;
    switch (x->kind) {
    case VX_BOXED_INT:
      return vx_int(a) == vx_int(b);
    case VX_FLOAT:
      return vx_double(a) == vx_double(b);
    case VX_TEXT:
      return vx_text_order(a, b) == 0;
    case VX_CON: {
      if (x->tag != y->tag || x->count != y->count) return 0;
      int n = x->count;
      if (n == 0) return 1;
      for (int i = 0; i < n - 1; i++)
        if (!vx_eq(VX_F(a, i), VX_F(b, i))) return 0;
      a = VX_F(a, n - 1);
      b = VX_F(b, n - 1);
      break;
    }
    default:
      return 0;
    }
  }
}

static V vx_equal(V a, V b) { return VX_BOOL(vx_eq(a, b)); }
static V vx_not_equal(V a, V b) { return VX_BOOL(!vx_eq(a, b)); }
static V vx_int_equal(V a, V b) { return VX_BOOL(vx_int(a) == vx_int(b)); }
static V vx_int_not_equal(V a, V b) { return VX_BOOL(vx_int(a) != vx_int(b)); }
static V vx_not(V a) { return VX_BOOL(a != VX_TRUE); }

static V vx_int_compare(V a, V b) { return VX_INT_IMM(vx_int_order(a, b)); }
static V vx_float_compare(V a, V b) { return VX_INT_IMM(vx_float_order(a, b)); }
static V vx_text_compare(V a, V b) { return VX_INT_IMM(vx_text_order(a, b)); }

#define VX_COMPARISONS(type)                                                   \
  static V vx_##type##_lt(V a, V b) { return VX_BOOL(vx_##type##_order(a, b) < 0); } \
  static V vx_##type##_le(V a, V b) { return VX_BOOL(vx_##type##_order(a, b) <= 0); } \
  static V vx_##type##_gt(V a, V b) { return VX_BOOL(vx_##type##_order(a, b) > 0); } \
  static V vx_##type##_ge(V a, V b) { return VX_BOOL(vx_##type##_order(a, b) >= 0); }
VX_COMPARISONS(int)
VX_COMPARISONS(float)
VX_COMPARISONS(text)

static V vx_sign_lt(V order) { return VX_BOOL(vx_int(order) < 0); }
static V vx_sign_le(V order) { return VX_BOOL(vx_int(order) <= 0); }
static V vx_sign_gt(V order) { return VX_BOOL(vx_int(order) > 0); }
static V vx_sign_ge(V order) { return VX_BOOL(vx_int(order) >= 0); }

static V vx_just(V v) {
  V j = vx_con(0, VX_TAG_JUST, 1);
  VX_F(j, 0) = v;
  return j;
}

static V vx_unary(int tag, V v) {
  V c = vx_con(0, tag, 1);
  VX_F(c, 0) = v;
  return c;
}

static V vx_cons(V token, V head, V tail) {
  V c = vx_con(token, 0, 2);
  VX_F(c, 0) = head;
  VX_F(c, 1) = tail;
  return c;
}

/* The head and tail of a cell the caller owns, which it gives up; a unique
   cell comes back as a token for the next cell. */
static V vx_uncons(V cell, V *head, V *tail) {
  *head = VX_F(cell, 0);
  *tail = VX_F(cell, 1);
  if (vx_unique(cell)) return cell;
  vx_dup(*head);
  vx_dup(*tail);
  vx_drop(cell);
  return 0;
}

static V vx_list_map(V f, V items) {
  V result = VX_NIL, *end = &result;
  while (items != VX_NIL) {
    V x, rest;
    V token = vx_uncons(items, &x, &rest);
    vx_dup(f);
    V y = vx_call1(f, x);
    V cell = vx_cons(token, y, VX_NIL);
    *end = cell;
    end = &VX_F(cell, 1);
    items = rest;
  }
  vx_drop(f);
  return result;
}

static V vx_list_each(V f, V items) {
  while (items != VX_NIL) {
    V x, rest;
    vx_free_token(vx_uncons(items, &x, &rest));
    vx_dup(f);
    vx_drop(vx_call1(f, x));
    items = rest;
  }
  vx_drop(f);
  return VX_UNIT;
}

static V vx_list_fold(V f, V total, V items) {
  while (items != VX_NIL) {
    V x, rest;
    vx_free_token(vx_uncons(items, &x, &rest));
    vx_dup(f);
    total = vx_call2(f, total, x);
    items = rest;
  }
  vx_drop(f);
  return total;
}

static V vx_list_find(V f, V items) {
  while (items != VX_NIL) {
    V x, rest;
    vx_free_token(vx_uncons(items, &x, &rest));
    vx_dup(f);
    vx_dup(x);
    if (vx_call1(f, x) == VX_TRUE) {
      vx_drop(f);
      vx_drop(rest);
      return vx_just(x);
    }
    vx_drop(x);
    items = rest;
  }
  vx_drop(f);
  return VX_ENUM(VX_TAG_NOTHING);
}

static V vx_list_drop(V count, V items) {
  int64_t n = vx_int(count);
  vx_drop(count);
  while (n > 0 && items != VX_NIL) {
    V rest = VX_F(items, 1);
    vx_dup(rest);
    vx_drop(items);
    items = rest;
    n--;
  }
  return items;
}

/* The unique cells at the front of [a] are kept and linked to [b]; the
   first shared cell and those after it are copied. */
static V vx_list_append(V a, V b) {
  V *end = &a;
  while (*end != VX_NIL && vx_unique(*end)) {
    VX_COUNT(vx_reused++);
    end = &VX_F(*end, 1);
  }
  V shared = *end;
  for (V cell = shared; cell != VX_NIL; cell = VX_F(cell, 1)) {
    vx_dup(VX_F(cell, 0));
    V copy = vx_cons(0, VX_F(cell, 0), VX_NIL);
    *end = copy;
    end = &VX_F(copy, 1);
  }
  *end = b;
  vx_drop(shared);
  return a;
}

static V vx_parse_int(V text) {
  const char *s = vx_txt(text)->bytes;
  int64_t len = vx_txt(text)->len, i = 0;
  int negative = len > 0 && s[0] == '-';
  if (negative) i = 1;
  if (i == len) return VX_ENUM(VX_TAG_NOTHING);
  uint64_t limit = negative ? (uint64_t)INT64_MAX + 1 : (uint64_t)INT64_MAX;
  uint64_t n = 0;
  for (; i < len; i++) {
    if (s[i] < '0' || s[i] > '9') return VX_ENUM(VX_TAG_NOTHING);
    unsigned d = (unsigned)(s[i] - '0');
    if (n > (limit - d) / 10) return VX_ENUM(VX_TAG_NOTHING);
    n = n * 10 + d;
  }
  return vx_just(vx_mkint(negative ? (int64_t)(0 - n) : (int64_t)n));
}

/* The operations of the real handlers borrow their arguments. */

static V vx_console_print(V text) {
  vx_output(vx_txt(text)->bytes, (size_t)vx_txt(text)->len);
  vx_output("\n", 1);
  return VX_UNIT;
}

static V vx_clock_now(V unit) {
  (void)unit;
  struct timeval now;
  gettimeofday(&now, NULL);
  double millis = (double)now.tv_sec * 1000.0 + (double)now.tv_usec / 1000.0;
  return vx_unary(VX_TAG_DURATION, vx_mkint((int64_t)millis));
}

static V vx_net_get(V url) {
  (void)url;
  V reason = vx_text_of("network access is not available", 31);
  return vx_unary(VX_TAG_ERR, vx_unary(VX_TAG_REFUSED, reason));
}

static V vx_files_problem(int error) {
  switch (error) {
  case ENOENT:
    return VX_ENUM(VX_TAG_MISSING);
  case EACCES:
  case EPERM:
    return VX_ENUM(VX_TAG_DENIED);
  case EISDIR:
    return vx_unary(VX_TAG_FAILED, vx_text_of("is a directory", 14));
  default: {
    const char *message = strerror(error);
    return vx_unary(VX_TAG_FAILED, vx_text_of(message, strlen(message)));
  }
  }
}

static V vx_files_error(int error) {
  return vx_unary(VX_TAG_ERR, vx_files_problem(error));
}

/* A path with a NUL byte names no file, as in OCaml's Unix. */
static int vx_c_path(V path) {
  return memchr(vx_txt(path)->bytes, 0, (size_t)vx_txt(path)->len) == NULL;
}

static V vx_files_read(V path) {
  if (!vx_c_path(path)) return vx_files_error(ENOENT);
  int fd = open(vx_txt(path)->bytes, O_RDONLY | O_CLOEXEC);
  if (fd < 0) return vx_files_error(errno);
  struct stat info;
  if (fstat(fd, &info) == 0 && S_ISDIR(info.st_mode)) {
    close(fd);
    return vx_files_error(EISDIR);
  }
  size_t cap = 4096, len = 0;
  char *bytes = malloc(cap);
  if (!bytes) vx_abort("voxi: out of memory\n");
  for (;;) {
    if (len == cap) {
      cap *= 2;
      bytes = realloc(bytes, cap);
      if (!bytes) vx_abort("voxi: out of memory\n");
    }
    ssize_t got = read(fd, bytes + len, cap - len);
    if (got < 0) {
      if (errno == EINTR) continue;
      int error = errno;
      free(bytes);
      close(fd);
      return vx_files_error(error);
    }
    if (got == 0) break;
    len += (size_t)got;
  }
  close(fd);
  V result;
  if (vx_valid_utf8((const unsigned char *)bytes, len))
    result = vx_unary(VX_TAG_OK, vx_text_of(bytes, len));
  else
    result = vx_unary(VX_TAG_ERR,
                      vx_unary(VX_TAG_FAILED, vx_text_of("not valid UTF-8", 15)));
  free(bytes);
  return result;
}

static V vx_files_write(V path, V text) {
  if (!vx_c_path(path)) return vx_files_error(ENOENT);
  int fd = open(vx_txt(path)->bytes, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC,
                0666);
  if (fd < 0) return vx_files_error(errno);
  const char *bytes = vx_txt(text)->bytes;
  size_t len = (size_t)vx_txt(text)->len;
  while (len > 0) {
    ssize_t written = write(fd, bytes, len);
    if (written < 0) {
      if (errno == EINTR) continue;
      int error = errno;
      close(fd);
      return vx_files_error(error);
    }
    bytes += written;
    len -= (size_t)written;
  }
  if (close(fd) != 0) return vx_files_error(errno);
  return vx_unary(VX_TAG_OK, VX_UNIT);
}

static V vx_equal_code(V self, V *args) {
  (void)self;
  V r = vx_equal(args[0], args[1]);
  vx_drop(args[0]);
  vx_drop(args[1]);
  return r;
}

static vx_closure vx_equal_closure = {VX_STATIC(VX_CLOSURE), vx_equal_code, 2};
static struct {
  vx_header h;
  V f[1];
} vx_eq_dictionary = {VX_STATIC(VX_CON), {(V)&vx_equal_closure}};

/* Cached top-level constants, released at exit in debug builds so that the
   live count must come back to zero. */
static V *vx_constants[VX_CONSTANTS + 1];
static int vx_constant_count;

static void vx_keep_constant(V *slot) { vx_constants[vx_constant_count++] = slot; }

static void vx_constant_cycle(const char *name) {
  char message[512];
  snprintf(message, sizeof message, "voxi: constant %s depends on itself\n",
           name);
  vx_abort(message);
}

#define VX_STACK_SIZE ((size_t)64 << 20)
#define VX_STACK_MARGIN ((size_t)1 << 20)

static V (*vx_entry)(V arguments);
static V vx_arguments;

static size_t vx_stack_size;

static void *vx_thread(void *unused) {
  (void)unused;
  vx_stack_limit =
      (uintptr_t)__builtin_frame_address(0) - vx_stack_size + VX_STACK_MARGIN;
  vx_drop(vx_run(vx_entry(vx_arguments)));
  return NULL;
}

static int vx_main(int argc, char **argv, V (*entry)(V)) {
  for (int i = 1; i < argc; i++)
    if (!vx_valid_utf8((const unsigned char *)argv[i], strlen(argv[i]))) {
      fprintf(stderr, "voxi: argument %d is not valid UTF-8\n", i);
      return 1;
    }
  V arguments = VX_NIL;
  for (int i = argc - 1; i >= 1; i--)
    arguments = vx_cons(0, vx_text_of(argv[i], strlen(argv[i])), arguments);
  vx_entry = entry;
  vx_arguments = arguments;
  pthread_attr_t attributes;
  pthread_attr_init(&attributes);
  pthread_attr_setstacksize(&attributes, VX_STACK_SIZE);
  if (pthread_attr_getstacksize(&attributes, &vx_stack_size) != 0 ||
      vx_stack_size <= 2 * VX_STACK_MARGIN)
    vx_abort("voxi: out of memory\n");
  pthread_t thread;
  if (pthread_create(&thread, &attributes, vx_thread, NULL) != 0)
    vx_abort("voxi: out of memory\n");
  pthread_join(thread, NULL);
  vx_flush();
#ifdef VX_DEBUG
  for (int i = 0; i < vx_constant_count; i++) vx_drop(*vx_constants[i]);
  if (getenv("VOXI_RC_STATS"))
    fprintf(stderr, "voxi: %lld allocated, %lld reused\n",
            (long long)vx_allocated, (long long)vx_reused);
  if (vx_live != 0) {
    fprintf(stderr, "voxi: %lld objects leaked\n", (long long)vx_live);
    return 3;
  }
#endif
  return 0;
}
