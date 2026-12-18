/* A call in tail position stores its function and arguments here
   and returns VX_TAILCALL; [vx_run] makes the pending calls until a value
   comes back, so tail calls do not grow the C stack. */

typedef struct {
  V fn;
  int n;
  V args[VX_MAX_ARGS];
} vx_pending_call;

VX_DECL vx_pending_call vx_pending;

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
