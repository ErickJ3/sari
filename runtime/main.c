/* Cached top-level constants, released at exit in debug builds so that the
   live count must come back to zero. */
static V *vx_constants[VX_CONSTANTS + 1];
static int vx_constant_count;

VX_DEF void vx_keep_constant(V *slot) {
  vx_constants[vx_constant_count++] = slot;
}

VX_DEF void vx_constant_cycle(const char *name) {
  char message[512];
  snprintf(message, sizeof message, "voxi: constant %s depends on itself\n",
           name);
  vx_abort(message);
}

#define VX_STACK_SIZE ((size_t)64 << 20)
#define VX_STACK_MARGIN ((size_t)1 << 20)

VX_DEF uintptr_t vx_stack_limit = 0;
static V (*vx_entry)(V arguments);
static V vx_arguments;

static size_t vx_stack_size;
static int vx_status;

/* main returns () or an Int, and () is never the shape of an Int. */
static int vx_exit_status(V result) {
  if (result == VX_UNIT) return 0;
  int64_t n = vx_int(result);
  return n >= 0 && n <= 255 ? (int)n : 1;
}

static void *vx_thread(void *unused) {
  (void)unused;
  vx_stack_limit =
      (uintptr_t)__builtin_frame_address(0) - vx_stack_size + VX_STACK_MARGIN;
  V result = vx_run(vx_entry(vx_arguments));
  vx_status = vx_exit_status(result);
  vx_drop(result);
  return NULL;
}

VX_DEF int vx_main(int argc, char **argv, V (*entry)(V)) {
  for (int i = 1; i < argc; i++)
    if (!vx_valid_utf8((const unsigned char *)argv[i], strlen(argv[i]))) {
      fprintf(stderr, "voxi: argument %d is not valid UTF-8\n", i);
      return 1;
    }
  signal(SIGPIPE, SIG_IGN);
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
    fprintf(stderr,
            "voxi: %lld allocated, %lld reused, %lld dups, %lld drops\n",
            (long long)vx_allocated, (long long)vx_reused, (long long)vx_dups,
            (long long)vx_drops);
  if (vx_live != 0) {
    fprintf(stderr, "voxi: %lld objects leaked\n", (long long)vx_live);
    return 3;
  }
#endif
  return vx_status;
}
