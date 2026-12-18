/* The standard output of Console.print and Stdout.write, written out each
   time the buffer fills. A write that fails returns its errno and drops the
   buffer and the rest of the text. */
static char vx_out[1 << 16];
static size_t vx_out_len;

static int vx_write_all(int fd, const char *bytes, size_t len) {
  while (len > 0) {
    ssize_t written = write(fd, bytes, len);
    if (written < 0) {
      if (errno == EINTR) continue;
      return errno;
    }
    bytes += written;
    len -= (size_t)written;
  }
  return 0;
}

static int vx_flush(void) {
  size_t len = vx_out_len;
  vx_out_len = 0;
  return vx_write_all(1, vx_out, len);
}

static int vx_output(const char *bytes, size_t len) {
  while (len > 0) {
    size_t room = sizeof vx_out - vx_out_len;
    size_t part = len < room ? len : room;
    memcpy(vx_out + vx_out_len, bytes, part);
    vx_out_len += part;
    bytes += part;
    len -= part;
    if (vx_out_len == sizeof vx_out) {
      int error = vx_flush();
      if (error) return error;
    }
  }
  return 0;
}

static void vx_abort(const char *message) {
  vx_flush();
  vx_write_all(2, message, strlen(message));
  exit(2);
}

/* Kept out of line: every generated function checks the stack, and an inlined
   copy at each check made clang -O2 about 10% slower on large programs. */
__attribute__((noinline, cold)) static void vx_stack_overflow(void) {
  vx_abort("voxi: stack overflow\n");
}

static V vx_unreachable(void) {
  vx_flush();
  const char *message = "voxi: internal error: no case matches\n";
  vx_write_all(2, message, strlen(message));
  abort();
}
