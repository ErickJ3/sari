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

   VX_DECL declares in runtime.h what owner.c, or net.c for Net and Fetch,
   defines with VX_DEF. A program built as one unit defines VX_SINGLE_UNIT
   and keeps all of it static, so that clang sees every helper as local. */
#ifdef VX_SINGLE_UNIT
#define VX_DECL static
#define VX_DEF static
#define VX_NORETURN
#else
#define VX_DECL extern
#define VX_DEF
/* A one-unit build sees the bodies of the aborts and knows they never
   return. A unit of a split build sees only these declarations, so they
   say it, or the unit keeps a path after every stack check. */
#define VX_NORETURN __attribute__((noreturn))
#endif

typedef uintptr_t V;

_Static_assert(sizeof(V) == 8, "voxi needs a 64-bit target");

/* 8 bytes, so that a cell of n fields takes n + 1 words:

     0        4        6        8
     +--------+--------+--------+
     |   rc   |  tag   | count  |
     +--------+--------+--------+

   [tag] is the constructor's tag for a constructor cell; the other kinds
   of cell take the tags from VX_CLOSURE up, so the constructors of a type
   must stay below VX_CLOSURE and a cell below 65536 fields. */
typedef struct {
  int32_t rc;
  uint16_t tag;
  uint16_t count;
} vx_header;

_Static_assert(sizeof(vx_header) == 8, "fields must stay 8-byte aligned");

enum {
  VX_CON = 0,
  VX_CLOSURE = 0xFFFB,
  VX_BOXED_INT,
  VX_FLOAT,
  VX_TEXT,
  VX_BYTES,
};

static inline int vx_is_con(vx_header *h) { return h->tag < VX_CLOSURE; }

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

/* A Text, or Bytes under the tag VX_BYTES. */
typedef struct {
  vx_header h;
  int64_t len;
  const char *bytes;
} vx_text;

static inline vx_text *vx_txt(V v) { return (vx_text *)v; }

static int vx_text_is(V v, const char *bytes, int64_t len) {
  return vx_txt(v)->len == len && memcmp(vx_txt(v)->bytes, bytes, len) == 0;
}

typedef V (*vx_code)(V self, V *args);

/* A closure owns [count] captured values. Arity 0 is a thunk, run where it
   is read from a handler or a dictionary. */
typedef struct {
  vx_header h;
  vx_code code;
  int64_t arity;
  V free[];
} vx_closure;

#define VX_STATIC(tag) {0, tag, 0}
#define VX_INT_IMM(n) ((V)(((uint64_t)(n) << 1) | 1))
#define VX_ENUM(t) ((V)(((uintptr_t)(t) << 2) | 2))
#define VX_UNIT VX_ENUM(0)
#define VX_NIL VX_ENUM(0)
#define VX_TAILCALL ((V)4)
#define VX_TRUE VX_ENUM(VX_TAG_TRUE)
#define VX_FALSE VX_ENUM(VX_TAG_FALSE)
#define VX_BOOL(c) ((c) ? VX_TRUE : VX_FALSE)
#ifdef VX_DEBUG
VX_DECL void vx_freed_use(const char *operation) VX_NORETURN;
static inline V vx_live_cell(V v) {
  if (((vx_header *)v)->rc < 0) vx_freed_use("field read");
  return v;
}
#define VX_F(v, i) (((vx_obj *)vx_live_cell(v))->f[i])
#define VX_FREE(v, i) (((vx_closure *)vx_live_cell(v))->free[i])
#else
#define VX_F(v, i) (((vx_obj *)(v))->f[i])
#define VX_FREE(v, i) (((vx_closure *)(v))->free[i])
#endif

static inline int vx_is_ptr(V v) { return (v & 7) == 0; }

/* The scalar result of a call, hidden from the C compiler: it would turn a
   recursion like [f n = 1 + f (n + 1)] into a loop with an accumulator, and
   an endless one would never reach the stack check. */
#define VX_OPAQUE_INT64(x) __asm__ volatile("" : "+r"(x))
#if defined(__x86_64__)
#define VX_OPAQUE_DOUBLE(x) __asm__ volatile("" : "+x"(x))
#elif defined(__aarch64__)
#define VX_OPAQUE_DOUBLE(x) __asm__ volatile("" : "+w"(x))
#else
#define VX_OPAQUE_DOUBLE(x) __asm__ volatile("" : "+m"(x))
#endif

/* Every generated function and recursive runtime routine checks the stack
   on entry: below [vx_stack_limit] it reports the overflow. */
VX_DECL uintptr_t vx_stack_limit;
VX_DECL void vx_stack_overflow(void)
    __attribute__((noinline, cold)) VX_NORETURN;
#define VX_CHECK_STACK()                                                       \
  do {                                                                         \
    if ((uintptr_t)__builtin_frame_address(0) < vx_stack_limit)               \
      vx_stack_overflow();                                                     \
  } while (0)

static inline int vx_tag(V v) {
  return (v & 3) == 2 ? (int)(v >> 2) : ((vx_header *)v)->tag;
}
