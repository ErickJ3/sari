/* A call in tail position stores its function and arguments here
   and returns SR_TAILCALL; [sr_run] makes the pending calls until a value
   comes back, so tail calls do not grow the C stack. */

typedef struct {
  V fn;
  int n;
  V args[SR_MAX_ARGS];
} sr_pending_call;

SR_DECL sr_pending_call sr_pending;

static V sr_tail(V fn, int n, const V *args) {
  sr_pending.fn = fn;
  sr_pending.n = n;
  memcpy(sr_pending.args, args, n * sizeof(V));
  return SR_TAILCALL;
}

static V sr_apply(V f, int n, V *args);

static V sr_resume(void) {
  V args[SR_MAX_ARGS];
  int n = sr_pending.n;
  memcpy(args, sr_pending.args, n * sizeof(V));
  return sr_apply(sr_pending.fn, n, args);
}

static inline V sr_run(V r) {
  while (r == SR_TAILCALL) r = sr_resume();
  return r;
}

static V sr_pap_code(V self, V *args) {
  sr_closure *p = (sr_closure *)self;
  int given = p->h.count - 1;
  int rest = (int)p->arity;
  V f = p->free[0];
  V all[SR_MAX_ARGS];
  for (int i = 0; i < given; i++) all[i] = p->free[1 + i];
  memcpy(all + given, args, rest * sizeof(V));
  if (p->h.rc == 1)
    sr_release(p);
  else {
    sr_dup(f);
    for (int i = 0; i < given; i++) sr_dup(all[i]);
    sr_drop(self);
  }
  return sr_apply(f, given + rest, all);
}

/* Takes [f] and [args]; the result may be SR_TAILCALL. */
static V sr_apply(V f, int n, V *args) {
  SR_CHECK_STACK();
  for (;;) {
    sr_closure *c = (sr_closure *)f;
    int arity = (int)c->arity;
    if (n == arity) return c->code(f, args);
    if (n < arity) {
      V p = sr_closure_new(sr_pap_code, arity - n, n + 1);
      SR_FREE(p, 0) = f;
      memcpy(&SR_FREE(p, 1), args, n * sizeof(V));
      return p;
    }
    f = sr_run(c->code(f, args));
    args += arity;
    n -= arity;
  }
}

static V sr_call1(V f, V a) { return sr_run(sr_apply(f, 1, &a)); }

static V sr_call2(V f, V a, V b) {
  V args[2] = {a, b};
  return sr_run(sr_apply(f, 2, args));
}

/* Borrows [obj]. */
static V sr_member(V obj, int i) {
  V m = SR_F(obj, i);
  sr_dup(m);
  if (((sr_closure *)m)->arity == 0) return sr_run(sr_apply(m, 0, NULL));
  return m;
}

static V sr_compose_code(V self, V *args) {
  V first = SR_FREE(self, 0), second = SR_FREE(self, 1);
  sr_dup(first);
  sr_dup(second);
  sr_drop(self);
  V middle = sr_call1(first, args[0]);
  return sr_tail(second, 1, &middle);
}

static V sr_compose(V first, V second) {
  V c = sr_closure_new(sr_compose_code, 1, 2);
  SR_FREE(c, 0) = first;
  SR_FREE(c, 1) = second;
  return c;
}
