#ifndef SR_SINGLE_UNIT
const char SR_CONFIG_SYMBOL = 0;
#endif

SR_DEF sr_pending_call sr_pending = {0};

#ifdef SR_POOL_WORDS
SR_DEF void *sr_pool[SR_POOL_WORDS + 1] = {0};
#endif

#ifdef SR_DEBUG
SR_DEF int64_t sr_live = 0, sr_allocated = 0, sr_reused = 0, sr_dups = 0,
               sr_drops = 0;

SR_DEF void sr_freed_use(const char *operation) {
  char message[128];
  snprintf(message, sizeof message,
           "sari: internal error: %s of a freed object\n", operation);
  sr_flush();
  sr_write_all(2, message, strlen(message));
  exit(4);
}
#endif

/* Freeing walks an explicit stack, so a long list does not deepen the C
   stack. */
static V *sr_dead;
static size_t sr_dead_len, sr_dead_cap;

static void sr_push_dead(V v) {
  if (sr_dead_len == sr_dead_cap) {
    sr_dead_cap = sr_dead_cap ? 2 * sr_dead_cap : 256;
    sr_dead = realloc(sr_dead, sr_dead_cap * sizeof(V));
    if (!sr_dead) sr_abort("sari: out of memory\n");
  }
  sr_dead[sr_dead_len++] = v;
}

static void sr_drop_child(V v) {
  if (!sr_is_ptr(v)) return;
  sr_header *h = (sr_header *)v;
  SR_IN_DEBUG(sr_check_live(h, "drop"); if (h->rc > 0) sr_drops++);
  if (h->rc > 1)
    h->rc--;
  else if (h->rc == 1)
    sr_push_dead(v);
}

SR_DEF void sr_free(V v) {
  size_t base = sr_dead_len;
  sr_push_dead(v);
  while (sr_dead_len > base) {
    V o = sr_dead[--sr_dead_len];
    sr_header *h = (sr_header *)o;
    if (sr_is_con(h))
      for (int i = 0; i < h->count; i++) sr_drop_child(SR_F(o, i));
    else if (h->tag == SR_CLOSURE)
      for (int i = 0; i < h->count; i++) sr_drop_child(SR_FREE(o, i));
    sr_release(h);
  }
}
