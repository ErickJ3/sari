static char vx_out[1 << 16];
static size_t vx_out_len;

static void vx_write_all(int fd, const char *bytes, size_t len) {
  while (len > 0) {
    ssize_t written = write(fd, bytes, len);
    if (written < 0) {
      if (errno == EINTR) continue;
      return;
    }
    bytes += written;
    len -= (size_t)written;
  }
}

static void vx_flush(void) {
  vx_write_all(1, vx_out, vx_out_len);
  vx_out_len = 0;
}

static void vx_output(const char *bytes, size_t len) {
  if (vx_out_len + len > sizeof vx_out) vx_flush();
  if (len > sizeof vx_out)
    vx_write_all(1, bytes, len);
  else {
    memcpy(vx_out + vx_out_len, bytes, len);
    vx_out_len += len;
  }
}

static void vx_abort(const char *message) {
  vx_flush();
  vx_write_all(2, message, strlen(message));
  exit(2);
}

static void vx_stack_overflow(void) { vx_abort("voxi: stack overflow\n"); }

static V vx_unreachable(void) {
  vx_flush();
  const char *message = "voxi: internal error: no case matches\n";
  vx_write_all(2, message, strlen(message));
  abort();
}
