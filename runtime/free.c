#ifndef VX_SINGLE_UNIT
const char VX_CONFIG_SYMBOL = 0;
#endif

VX_DEF vx_pending_call vx_pending = {0};

#ifdef VX_POOL_WORDS
VX_DEF void *vx_pool[VX_POOL_WORDS + 1] = {0};
#endif

#ifdef VX_DEBUG
VX_DEF int64_t vx_live = 0, vx_allocated = 0, vx_reused = 0, vx_dups = 0,
               vx_drops = 0;

VX_DEF void vx_freed_use(const char *operation) {
  char message[128];
  snprintf(message, sizeof message,
           "voxi: internal error: %s of a freed object\n", operation);
  vx_flush();
  vx_write_all(2, message, strlen(message));
  exit(4);
}
#endif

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

VX_DEF void vx_free(V v) {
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
