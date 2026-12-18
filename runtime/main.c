/* Cached top-level constants, released at exit in debug builds so that the
   live count must come back to zero. */
static V *sr_constants[SR_CONSTANTS + 1];
static int sr_constant_count;

SR_DEF void sr_keep_constant(V *slot) {
  sr_constants[sr_constant_count++] = slot;
}

SR_DEF void sr_constant_cycle(const char *name) {
  char message[512];
  snprintf(message, sizeof message, "sari: constant %s depends on itself\n",
           name);
  sr_abort(message);
}

#define SR_STACK_SIZE ((size_t)64 << 20)
#define SR_STACK_MARGIN ((size_t)1 << 20)

SR_DEF uintptr_t sr_stack_limit = 0;
static V (*sr_entry)(V arguments);
static V sr_arguments;

static size_t sr_stack_size;
static int sr_status;

/* main returns () or an Int, and () is never the shape of an Int. */
static int sr_exit_status(V result) {
  if (result == SR_UNIT) return 0;
  int64_t n = sr_int(result);
  return n >= 0 && n <= 255 ? (int)n : 1;
}

static void *sr_thread(void *unused) {
  (void)unused;
  sr_stack_limit =
      (uintptr_t)__builtin_frame_address(0) - sr_stack_size + SR_STACK_MARGIN;
  V result = sr_run(sr_entry(sr_arguments));
  sr_status = sr_exit_status(result);
  sr_drop(result);
  return NULL;
}

SR_DEF int sr_main(int argc, char **argv, V (*entry)(V)) {
  for (int i = 1; i < argc; i++)
    if (!sr_valid_utf8((const unsigned char *)argv[i], strlen(argv[i]))) {
      fprintf(stderr, "sari: argument %d is not valid UTF-8\n", i);
      return 1;
    }
  signal(SIGPIPE, SIG_IGN);
  V arguments = SR_NIL;
  for (int i = argc - 1; i >= 1; i--)
    arguments = sr_cons(0, sr_text_of(argv[i], strlen(argv[i])), arguments);
  sr_entry = entry;
  sr_arguments = arguments;
  pthread_attr_t attributes;
  pthread_attr_init(&attributes);
  pthread_attr_setstacksize(&attributes, SR_STACK_SIZE);
  if (pthread_attr_getstacksize(&attributes, &sr_stack_size) != 0 ||
      sr_stack_size <= 2 * SR_STACK_MARGIN)
    sr_abort("sari: out of memory\n");
  pthread_t thread;
  if (pthread_create(&thread, &attributes, sr_thread, NULL) != 0)
    sr_abort("sari: out of memory\n");
  pthread_join(thread, NULL);
  sr_flush();
#ifdef SR_DEBUG
  for (int i = 0; i < sr_constant_count; i++) sr_drop(*sr_constants[i]);
  if (getenv("SARI_RC_STATS"))
    fprintf(stderr,
            "sari: %lld allocated, %lld reused, %lld dups, %lld drops\n",
            (long long)sr_allocated, (long long)sr_reused, (long long)sr_dups,
            (long long)sr_drops);
  if (sr_live != 0) {
    fprintf(stderr, "sari: %lld objects leaked\n", (long long)sr_live);
    return 3;
  }
#endif
  return sr_status;
}
