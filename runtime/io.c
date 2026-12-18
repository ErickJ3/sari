/* The standard output of Console.print and Stdout.write, written out each
   time the buffer fills. A write that fails returns its errno and drops the
   buffer and the rest of the text. */
static char sr_out[1 << 16];
static size_t sr_out_len;

static int sr_write_all(int fd, const char *bytes, size_t len) {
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

static int sr_flush(void) {
  size_t len = sr_out_len;
  sr_out_len = 0;
  return sr_write_all(1, sr_out, len);
}

static int sr_output(const char *bytes, size_t len) {
  while (len > 0) {
    size_t room = sizeof sr_out - sr_out_len;
    size_t part = len < room ? len : room;
    memcpy(sr_out + sr_out_len, bytes, part);
    sr_out_len += part;
    bytes += part;
    len -= part;
    if (sr_out_len == sizeof sr_out) {
      int error = sr_flush();
      if (error) return error;
    }
  }
  return 0;
}

SR_DEF void sr_abort(const char *message) {
  sr_flush();
  sr_write_all(2, message, strlen(message));
  exit(2);
}

/* Kept out of line: every generated function checks the stack, and an inlined
   copy at each check made clang -O2 about 10% slower on large programs. */
SR_DEF void sr_stack_overflow(void) {
  sr_abort("sari: stack overflow\n");
}

SR_DEF V sr_unreachable(void) {
  sr_flush();
  const char *message = "sari: internal error: no case matches\n";
  sr_write_all(2, message, strlen(message));
  abort();
}
