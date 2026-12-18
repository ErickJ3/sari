/* Runtime of programs built by `sari build`. The compiler pastes this file
   into the C file of each program, after the #defines that give the tags of
   the standard constructors (SR_TAG_*) and SR_MAX_ARGS, and before the
   program itself.

   A value is one machine word:

     ...xxxxxxx1   Int that fits in 63 bits, shifted left by one
     ...tttttt10   constructor without arguments, tag t (also (), [] )
     ...xxxxx000   pointer to a heap object
     .......100   SR_TAILCALL, never a value

   A heap object starts with a header. Its reference count is 0 for a
   static object, which is never counted or freed. */

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#ifndef O_CLOEXEC
#define O_CLOEXEC 0
#endif

/* The runtime has two parts, joined by the definitions of the configuration:

     runtime.h   value.c ... primitives.h   types, macros, inline helpers;
                                            in every C unit of a program
     owner.c     io.c ... main.c            shared state and cold helpers;
                                            in exactly one unit

   SR_DECL declares in runtime.h what owner.c, or net.c for Net and Fetch,
   defines with SR_DEF. A program built as one unit defines SR_SINGLE_UNIT
   and keeps all of it static, so that clang sees every helper as local. */
#ifdef SR_SINGLE_UNIT
#define SR_DECL static
#define SR_DEF static
#define SR_NORETURN
#else
#define SR_DECL extern
#define SR_DEF
/* A one-unit build sees the bodies of the aborts and knows they never
   return. A unit of a split build sees only these declarations, so they
   say it, or the unit keeps a path after every stack check. */
#define SR_NORETURN __attribute__((noreturn))
#endif

typedef uintptr_t V;

_Static_assert(sizeof(V) == 8, "sari needs a 64-bit target");

/* 8 bytes, so that a cell of n fields takes n + 1 words:

     0        4        6        8
     +--------+--------+--------+
     |   rc   |  tag   | count  |
     +--------+--------+--------+

   [tag] is the constructor's tag for a constructor cell; the other kinds
   of cell take the tags from SR_CLOSURE up, so the constructors of a type
   must stay below SR_CLOSURE and a cell below 65536 fields. */
typedef struct {
  int32_t rc;
  uint16_t tag;
  uint16_t count;
} sr_header;

_Static_assert(sizeof(sr_header) == 8, "fields must stay 8-byte aligned");

enum {
  SR_CON = 0,
  SR_CLOSURE = 0xFFFB,
  SR_BOXED_INT,
  SR_FLOAT,
  SR_TEXT,
  SR_BYTES,
};

static inline int sr_is_con(sr_header *h) { return h->tag < SR_CLOSURE; }

/* Constructors, records, tuples, list cells (head, tail), handlers and
   dictionaries: [count] fields. */
typedef struct {
  sr_header h;
  V f[];
} sr_obj;

typedef struct {
  sr_header h;
  int64_t i;
} sr_boxed_int;

typedef struct {
  sr_header h;
  double d;
} sr_float;

/* A Text, or Bytes under the tag SR_BYTES. */
typedef struct {
  sr_header h;
  int64_t len;
  const char *bytes;
} sr_text;

static inline sr_text *sr_txt(V v) { return (sr_text *)v; }

static int sr_text_is(V v, const char *bytes, int64_t len) {
  return sr_txt(v)->len == len && memcmp(sr_txt(v)->bytes, bytes, len) == 0;
}

typedef V (*sr_code)(V self, V *args);

/* A closure owns [count] captured values. Arity 0 is a thunk, run where it
   is read from a handler or a dictionary. */
typedef struct {
  sr_header h;
  sr_code code;
  int64_t arity;
  V free[];
} sr_closure;

#define SR_STATIC(tag) {0, tag, 0}
#define SR_INT_IMM(n) ((V)(((uint64_t)(n) << 1) | 1))
#define SR_ENUM(t) ((V)(((uintptr_t)(t) << 2) | 2))
#define SR_UNIT SR_ENUM(0)
#define SR_NIL SR_ENUM(0)
#define SR_TAILCALL ((V)4)
#define SR_TRUE SR_ENUM(SR_TAG_TRUE)
#define SR_FALSE SR_ENUM(SR_TAG_FALSE)
#define SR_BOOL(c) ((c) ? SR_TRUE : SR_FALSE)
#ifdef SR_DEBUG
SR_DECL void sr_freed_use(const char *operation) SR_NORETURN;
static inline V sr_live_cell(V v) {
  if (((sr_header *)v)->rc < 0) sr_freed_use("field read");
  return v;
}
#define SR_F(v, i) (((sr_obj *)sr_live_cell(v))->f[i])
#define SR_FREE(v, i) (((sr_closure *)sr_live_cell(v))->free[i])
#else
#define SR_F(v, i) (((sr_obj *)(v))->f[i])
#define SR_FREE(v, i) (((sr_closure *)(v))->free[i])
#endif

static inline int sr_is_ptr(V v) { return (v & 7) == 0; }

/* The scalar result of a call, hidden from the C compiler: it would turn a
   recursion like [f n = 1 + f (n + 1)] into a loop with an accumulator, and
   an endless one would never reach the stack check. */
#define SR_OPAQUE_INT64(x) __asm__ volatile("" : "+r"(x))
#if defined(__x86_64__)
#define SR_OPAQUE_DOUBLE(x) __asm__ volatile("" : "+x"(x))
#elif defined(__aarch64__)
#define SR_OPAQUE_DOUBLE(x) __asm__ volatile("" : "+w"(x))
#else
#define SR_OPAQUE_DOUBLE(x) __asm__ volatile("" : "+m"(x))
#endif

/* Every generated function and recursive runtime routine checks the stack
   on entry: below [sr_stack_limit] it reports the overflow. */
SR_DECL uintptr_t sr_stack_limit;
SR_DECL void sr_stack_overflow(void)
    __attribute__((noinline, cold)) SR_NORETURN;
#define SR_CHECK_STACK()                                                       \
  do {                                                                         \
    if ((uintptr_t)__builtin_frame_address(0) < sr_stack_limit)               \
      sr_stack_overflow();                                                     \
  } while (0)

static inline int sr_tag(V v) {
  return (v & 3) == 2 ? (int)(v >> 2) : ((sr_header *)v)->tag;
}
