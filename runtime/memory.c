SR_DECL void sr_abort(const char *message) SR_NORETURN;
SR_DECL void sr_free(V v) __attribute__((noinline));

static size_t sr_cell_size(sr_header *h) {
  if (sr_is_con(h)) return sizeof(sr_obj) + h->count * sizeof(V);
  switch (h->tag) {
  case SR_CLOSURE:
    return sizeof(sr_closure) + h->count * sizeof(V);
  case SR_BOXED_INT:
    return sizeof(sr_boxed_int);
  case SR_FLOAT:
    return sizeof(sr_float);
  default:
    return sizeof(sr_text) + (size_t)((sr_text *)h)->len + 1;
  }
}

#ifdef SR_DEBUG
SR_DECL int64_t sr_live, sr_allocated, sr_reused, sr_dups, sr_drops;
#define SR_IN_DEBUG(statement) statement

/* A freed cell is poisoned and never handed back to malloc: a stale pointer
   then always reaches a cell marked freed, never a newer cell at the same
   address. The memory stays taken until the program exits. */
#define SR_FREED_RC INT32_MIN

static inline void sr_check_live(sr_header *h, const char *operation) {
  if (h->rc < 0) sr_freed_use(operation);
}

static void sr_poison(sr_header *h) {
  memset(h, 0xDB, sr_cell_size(h));
  h->rc = SR_FREED_RC;
}
#else
#define SR_IN_DEBUG(statement)
#endif

#if defined(__SANITIZE_ADDRESS__)
#define SR_ASAN
#elif defined(__has_feature)
#if __has_feature(address_sanitizer)
#define SR_ASAN
#endif
#endif

/* Outside debug builds, a freed cell of up to SR_POOL_WORDS words goes to
   the free list of its size, the next allocation of that size takes it,
   and it never goes back to malloc. Debug builds poison freed cells
   instead, and under AddressSanitizer a recycled cell would hide a use
   after free. Text and Bytes cells grow with realloc, so they stay with
   malloc. */
#if !defined(SR_DEBUG) && !defined(SR_ASAN)
#define SR_POOL_WORDS 16
/* A free cell links to the next one through its first word. The link is
   read with memcpy so that alias analysis cannot move the header writes of
   the new cell above the read; a plain store writes it, because a memcpy
   there hides the type and costs 7% on floatmath. */
SR_DECL void *sr_pool[SR_POOL_WORDS + 1];
#endif

static void (*sr_on_allocation_failure)(void *);
static void *sr_pending_result;

static void *sr_malloc(size_t size, int tag) {
#ifdef SR_POOL_WORDS
  size_t words = size / sizeof(V);
  if (tag != SR_TEXT && words <= SR_POOL_WORDS && sr_pool[words]) {
    void *p = sr_pool[words];
    memcpy(&sr_pool[words], p, sizeof(void *));
    return p;
  }
#endif
  void *p = malloc(size);
  if (!p) {
    if (sr_pending_result) sr_on_allocation_failure(sr_pending_result);
    sr_abort("sari: out of memory\n");
  }
  SR_IN_DEBUG(sr_live++; sr_allocated++);
  return p;
}

static void sr_release(void *p) {
  SR_IN_DEBUG(sr_live--; sr_poison(p); return);
#ifdef SR_POOL_WORDS
  sr_header *h = p;
  if (h->tag != SR_TEXT && h->tag != SR_BYTES) {
    size_t words = sr_cell_size(h) / sizeof(V);
    if (words <= SR_POOL_WORDS) {
      *(void **)p = sr_pool[words];
      sr_pool[words] = p;
      return;
    }
  }
#endif
  free(p);
}

static void *sr_alloc(size_t size, int tag, int count) {
  sr_header *h = sr_malloc(size, tag);
  h->rc = 1;
  h->tag = (uint16_t)tag;
  h->count = (uint16_t)count;
  return h;
}

/* Forced inline: clang otherwise calls sr_drop out of line, about 30% of
   rbtree's time. Freeing stays a call to keep each drop site small. */
__attribute__((always_inline)) static inline void sr_dup(V v) {
  if (sr_is_ptr(v)) {
    sr_header *h = (sr_header *)v;
    SR_IN_DEBUG(sr_check_live(h, "dup"); if (h->rc > 0) sr_dups++);
    if (h->rc > 0) h->rc++;
  }
}

__attribute__((always_inline)) static inline void sr_drop(V v) {
  if (sr_is_ptr(v)) {
    sr_header *h = (sr_header *)v;
    SR_IN_DEBUG(sr_check_live(h, "drop"); if (h->rc > 0) sr_drops++);
    if (h->rc > 1)
      h->rc--;
    else if (h->rc == 1)
      sr_free(v);
  }
}

static inline int sr_unique(V v) { return ((sr_header *)v)->rc == 1; }

/* A drop of a cell known not to be unique. */
static inline void sr_decref(V v) {
  sr_header *h = (sr_header *)v;
  SR_IN_DEBUG(sr_check_live(h, "drop"); if (h->rc > 0) sr_drops++);
  if (h->rc > 1) h->rc--;
}

/* A drop of a unique constructor cell whose fields were already dropped or
   given away. */
static inline void sr_free_cell(V v) {
  SR_IN_DEBUG(sr_drops++);
  sr_release((void *)v);
}

/* A constructor cell the program no longer uses: when it is unique its
   fields are released and its memory comes back as a token for the next
   allocation of the same size; otherwise the token is 0. */
static V sr_reuse_token(V v) {
  sr_header *h = (sr_header *)v;
  if (h->rc != 1) {
    sr_drop(v);
    return 0;
  }
  for (int i = 0; i < h->count; i++) sr_drop(SR_F(v, i));
  return v;
}

static void sr_free_token(V token) {
  if (token) sr_release((void *)token);
}

static V sr_con(V token, int tag, int count) {
  sr_header *h;
  if (token) {
    SR_IN_DEBUG(sr_reused++);
    h = (sr_header *)token;
    h->rc = 1;
    h->tag = (uint16_t)tag;
    h->count = (uint16_t)count;
  } else
    h = sr_alloc(sizeof(sr_obj) + count * sizeof(V), tag, count);
  return (V)h;
}

/* A unique cell of the constructor about to be allocated, kept as it is. */
static inline V sr_reuse_in_place(V token) {
  SR_IN_DEBUG(sr_reused++);
  return token;
}

static V sr_just(V v) {
  V j = sr_con(0, SR_TAG_JUST, 1);
  SR_F(j, 0) = v;
  return j;
}

static V sr_unary(int tag, V v) {
  V c = sr_con(0, tag, 1);
  SR_F(c, 0) = v;
  return c;
}

static V sr_cons(V token, V head, V tail) {
  V c = sr_con(token, 0, 2);
  SR_F(c, 0) = head;
  SR_F(c, 1) = tail;
  return c;
}

static V sr_closure_new(sr_code code, int arity, int count) {
  sr_closure *c =
      sr_alloc(sizeof(sr_closure) + count * sizeof(V), SR_CLOSURE, count);
  c->code = code;
  c->arity = arity;
  return (V)c;
}

static V sr_text_new(int64_t len) {
  sr_text *t = sr_alloc(sizeof(sr_text) + (size_t)len + 1, SR_TEXT, 0);
  t->len = len;
  t->bytes = (const char *)(t + 1);
  ((char *)(t + 1))[len] = 0;
  return (V)t;
}

static V sr_text_of(const char *bytes, size_t len) {
  V t = sr_text_new((int64_t)len);
  memcpy((char *)sr_txt(t)->bytes, bytes, len);
  return t;
}
