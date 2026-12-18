static size_t vx_cell_size(vx_header *h) {
  if (vx_is_con(h)) return sizeof(vx_obj) + h->count * sizeof(V);
  switch (h->tag) {
  case VX_CLOSURE:
    return sizeof(vx_closure) + h->count * sizeof(V);
  case VX_BOXED_INT:
    return sizeof(vx_boxed_int);
  case VX_FLOAT:
    return sizeof(vx_float);
  default:
    return sizeof(vx_text) + (size_t)((vx_text *)h)->len + 1;
  }
}

#ifdef VX_DEBUG
static int64_t vx_live, vx_allocated, vx_reused, vx_dups, vx_drops;
#define VX_IN_DEBUG(statement) statement

/* A freed cell is poisoned and never handed back to malloc: a stale pointer
   then always reaches a cell marked freed, never a newer cell at the same
   address. The memory stays taken until the program exits. */
#define VX_FREED_RC INT32_MIN

static void vx_freed_use(const char *operation) {
  char message[128];
  snprintf(message, sizeof message,
           "voxi: internal error: %s of a freed object\n", operation);
  vx_flush();
  vx_write_all(2, message, strlen(message));
  exit(4);
}

static inline void vx_check_live(vx_header *h, const char *operation) {
  if (h->rc < 0) vx_freed_use(operation);
}

static void vx_poison(vx_header *h) {
  memset(h, 0xDB, vx_cell_size(h));
  h->rc = VX_FREED_RC;
}
#else
#define VX_IN_DEBUG(statement)
#endif

#if defined(__SANITIZE_ADDRESS__)
#define VX_ASAN
#elif defined(__has_feature)
#if __has_feature(address_sanitizer)
#define VX_ASAN
#endif
#endif

/* Outside debug builds, a freed cell of up to VX_POOL_WORDS words goes to
   the free list of its size, the next allocation of that size takes it,
   and it never goes back to malloc. Debug builds poison freed cells
   instead, and under AddressSanitizer a recycled cell would hide a use
   after free. Text and Bytes cells grow with realloc, so they stay with
   malloc. */
#if !defined(VX_DEBUG) && !defined(VX_ASAN)
#define VX_POOL_WORDS 16
/* A free cell links to the next one through its first word. The link is
   read with memcpy so that alias analysis cannot move the header writes of
   the new cell above the read; a plain store writes it, because a memcpy
   there hides the type and costs 7% on floatmath. */
static void *vx_pool[VX_POOL_WORDS + 1];
#endif

static void *vx_malloc(size_t size, int tag) {
#ifdef VX_POOL_WORDS
  size_t words = size / sizeof(V);
  if (tag != VX_TEXT && words <= VX_POOL_WORDS && vx_pool[words]) {
    void *p = vx_pool[words];
    memcpy(&vx_pool[words], p, sizeof(void *));
    return p;
  }
#endif
  void *p = malloc(size);
  if (!p) vx_abort("voxi: out of memory\n");
  VX_IN_DEBUG(vx_live++; vx_allocated++);
  return p;
}

static void vx_release(void *p) {
  VX_IN_DEBUG(vx_live--; vx_poison(p); return);
#ifdef VX_POOL_WORDS
  vx_header *h = p;
  if (h->tag != VX_TEXT && h->tag != VX_BYTES) {
    size_t words = vx_cell_size(h) / sizeof(V);
    if (words <= VX_POOL_WORDS) {
      *(void **)p = vx_pool[words];
      vx_pool[words] = p;
      return;
    }
  }
#endif
  free(p);
}

static void *vx_alloc(size_t size, int tag, int count) {
  vx_header *h = vx_malloc(size, tag);
  h->rc = 1;
  h->tag = (uint16_t)tag;
  h->count = (uint16_t)count;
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
  VX_IN_DEBUG(vx_check_live(h, "drop"); if (h->rc > 0) vx_drops++);
  if (h->rc > 1)
    h->rc--;
  else if (h->rc == 1)
    vx_push_dead(v);
}

__attribute__((noinline)) static void vx_free(V v) {
  size_t base = vx_dead_len;
  vx_push_dead(v);
  while (vx_dead_len > base) {
    V o = vx_dead[--vx_dead_len];
    vx_header *h = (vx_header *)o;
    if (vx_is_con(h))
      for (int i = 0; i < h->count; i++) vx_drop_child(VX_F(o, i));
    else if (h->tag == VX_CLOSURE)
      for (int i = 0; i < h->count; i++) vx_drop_child(VX_FREE(o, i));
    vx_release(h);
  }
}

/* Forced inline: clang otherwise calls vx_drop out of line, about 30% of
   rbtree's time. Freeing stays a call to keep each drop site small. */
__attribute__((always_inline)) static inline void vx_dup(V v) {
  if (vx_is_ptr(v)) {
    vx_header *h = (vx_header *)v;
    VX_IN_DEBUG(vx_check_live(h, "dup"); if (h->rc > 0) vx_dups++);
    if (h->rc > 0) h->rc++;
  }
}

__attribute__((always_inline)) static inline void vx_drop(V v) {
  if (vx_is_ptr(v)) {
    vx_header *h = (vx_header *)v;
    VX_IN_DEBUG(vx_check_live(h, "drop"); if (h->rc > 0) vx_drops++);
    if (h->rc > 1)
      h->rc--;
    else if (h->rc == 1)
      vx_free(v);
  }
}

static inline int vx_unique(V v) { return ((vx_header *)v)->rc == 1; }

/* A drop of a cell known not to be unique. */
static inline void vx_decref(V v) {
  vx_header *h = (vx_header *)v;
  VX_IN_DEBUG(vx_check_live(h, "drop"); if (h->rc > 0) vx_drops++);
  if (h->rc > 1) h->rc--;
}

/* A drop of a unique constructor cell whose fields were already dropped or
   given away. */
static inline void vx_free_cell(V v) {
  VX_IN_DEBUG(vx_drops++);
  vx_release((void *)v);
}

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
    VX_IN_DEBUG(vx_reused++);
    h = (vx_header *)token;
    h->rc = 1;
    h->tag = (uint16_t)tag;
    h->count = (uint16_t)count;
  } else
    h = vx_alloc(sizeof(vx_obj) + count * sizeof(V), tag, count);
  return (V)h;
}

/* A unique cell of the constructor about to be allocated, kept as it is. */
static inline V vx_reuse_in_place(V token) {
  VX_IN_DEBUG(vx_reused++);
  return token;
}

static V vx_just(V v) {
  V j = vx_con(0, VX_TAG_JUST, 1);
  VX_F(j, 0) = v;
  return j;
}

static V vx_closure_new(vx_code code, int arity, int count) {
  vx_closure *c =
      vx_alloc(sizeof(vx_closure) + count * sizeof(V), VX_CLOSURE, count);
  c->code = code;
  c->arity = arity;
  return (V)c;
}
