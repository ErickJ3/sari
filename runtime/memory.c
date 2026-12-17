#ifdef VX_DEBUG
static int64_t vx_live, vx_allocated, vx_reused, vx_dups, vx_drops;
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
  VX_COUNT(if (h->rc > 0) vx_drops++);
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
    VX_COUNT(if (h->rc > 0) vx_dups++);
    if (h->rc > 0) h->rc++;
  }
}

static inline void vx_drop(V v) {
  if (vx_is_ptr(v)) {
    vx_header *h = (vx_header *)v;
    VX_COUNT(if (h->rc > 0) vx_drops++);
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
