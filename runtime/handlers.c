/* The operations of the real handlers borrow their arguments. */

/* SIGPIPE is ignored so that Stdout.write sees EPIPE. Console.print cannot
   return it, so it dies as the signal would have. */
static V vx_console_print(V text) {
  int error = vx_output(vx_txt(text)->bytes, (size_t)vx_txt(text)->len);
  if (!error) error = vx_output("\n", 1);
  if (error == EPIPE) {
    signal(SIGPIPE, SIG_DFL);
    raise(SIGPIPE);
  }
  return VX_UNIT;
}

static V vx_stream_result(int error, int closed, int failed) {
  if (!error) return vx_unary(VX_TAG_OK, VX_UNIT);
  if (error == EPIPE) return vx_unary(VX_TAG_ERR, VX_ENUM(closed));
  const char *message = strerror(error);
  return vx_unary(VX_TAG_ERR,
                  vx_unary(failed, vx_text_of(message, strlen(message))));
}

static V vx_stdout_write(V text) {
  int error = vx_output(vx_txt(text)->bytes, (size_t)vx_txt(text)->len);
  return vx_stream_result(error, VX_TAG_STDOUT_CLOSED, VX_TAG_STDOUT_FAILED);
}

static V vx_stdout_flush(V unit) {
  (void)unit;
  return vx_stream_result(vx_flush(), VX_TAG_STDOUT_CLOSED,
                          VX_TAG_STDOUT_FAILED);
}

static V vx_stderr_write(V text) {
  int error = vx_write_all(2, vx_txt(text)->bytes, (size_t)vx_txt(text)->len);
  return vx_stream_result(error, VX_TAG_STDERR_CLOSED, VX_TAG_STDERR_FAILED);
}

static V vx_clock_now(V unit) {
  (void)unit;
  struct timeval now;
  gettimeofday(&now, NULL);
  double millis = (double)now.tv_sec * 1000.0 + (double)now.tv_usec / 1000.0;
  return vx_unary(VX_TAG_DURATION, vx_mkint((int64_t)millis));
}

static V vx_timer_elapsed(V unit) {
  (void)unit;
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  int64_t millis = (int64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
  return vx_unary(VX_TAG_DURATION, vx_mkint(millis));
}

static V vx_net_get(V url) {
  (void)url;
  V reason = vx_text_of("network access is not available", 31);
  return vx_unary(VX_TAG_ERR, vx_unary(VX_TAG_REFUSED, reason));
}

static V vx_files_problem(int error) {
  switch (error) {
  case ENOENT:
    return VX_ENUM(VX_TAG_MISSING);
  case EACCES:
  case EPERM:
    return VX_ENUM(VX_TAG_DENIED);
  case EISDIR:
    return vx_unary(VX_TAG_FAILED, vx_text_of("is a directory", 14));
  default: {
    const char *message = strerror(error);
    return vx_unary(VX_TAG_FAILED, vx_text_of(message, strlen(message)));
  }
  }
}

static V vx_files_error(int error) {
  return vx_unary(VX_TAG_ERR, vx_files_problem(error));
}

/* A path with a NUL byte names no file, as in OCaml's Unix. */
static int vx_c_path(V path) {
  return memchr(vx_txt(path)->bytes, 0, (size_t)vx_txt(path)->len) == NULL;
}

static V vx_files_read(V path) {
  if (!vx_c_path(path)) return vx_files_error(ENOENT);
  int fd = open(vx_txt(path)->bytes, O_RDONLY | O_CLOEXEC);
  if (fd < 0) return vx_files_error(errno);
  struct stat info;
  if (fstat(fd, &info) == 0 && S_ISDIR(info.st_mode)) {
    close(fd);
    return vx_files_error(EISDIR);
  }
  size_t cap = 4096, len = 0;
  char *bytes = malloc(cap);
  if (!bytes) vx_abort("voxi: out of memory\n");
  for (;;) {
    if (len == cap) {
      cap *= 2;
      bytes = realloc(bytes, cap);
      if (!bytes) vx_abort("voxi: out of memory\n");
    }
    ssize_t got = read(fd, bytes + len, cap - len);
    if (got < 0) {
      if (errno == EINTR) continue;
      int error = errno;
      free(bytes);
      close(fd);
      return vx_files_error(error);
    }
    if (got == 0) break;
    len += (size_t)got;
  }
  close(fd);
  V result;
  if (vx_valid_utf8((const unsigned char *)bytes, len))
    result = vx_unary(VX_TAG_OK, vx_text_of(bytes, len));
  else
    result = vx_unary(VX_TAG_ERR,
                      vx_unary(VX_TAG_FAILED, vx_text_of("not valid UTF-8", 15)));
  free(bytes);
  return result;
}

static V vx_files_write(V path, V text) {
  if (!vx_c_path(path)) return vx_files_error(ENOENT);
  int fd = open(vx_txt(path)->bytes, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC,
                0666);
  if (fd < 0) return vx_files_error(errno);
  const char *bytes = vx_txt(text)->bytes;
  size_t len = (size_t)vx_txt(text)->len;
  while (len > 0) {
    ssize_t written = write(fd, bytes, len);
    if (written < 0) {
      if (errno == EINTR) continue;
      int error = errno;
      close(fd);
      return vx_files_error(error);
    }
    bytes += written;
    len -= (size_t)written;
  }
  if (close(fd) != 0) return vx_files_error(errno);
  return vx_unary(VX_TAG_OK, VX_UNIT);
}

static V vx_stdin_failed(const char *reason) {
  return vx_unary(VX_TAG_ERR, vx_unary(VX_TAG_STDIN_FAILED,
                                       vx_text_of(reason, strlen(reason))));
}

/* A line without its LF, and without a CR right before that LF, as
   vx_text_lines splits. */
static V vx_stdin_line(V unit) {
  (void)unit;
  static char *line;
  static size_t cap;
  ssize_t len = getline(&line, &cap, stdin);
  if (len < 0) {
    if (feof(stdin)) return vx_unary(VX_TAG_OK, VX_ENUM(VX_TAG_NOTHING));
    if (errno == ENOMEM) vx_abort("voxi: out of memory\n");
    V failed = vx_stdin_failed(strerror(errno));
    clearerr(stdin);
    return failed;
  }
  if (len > 0 && line[len - 1] == '\n' && --len > 0 && line[len - 1] == '\r')
    len--;
  if (!vx_valid_utf8((const unsigned char *)line, (size_t)len))
    return vx_stdin_failed("not valid UTF-8");
  return vx_unary(VX_TAG_OK, vx_just(vx_text_of(line, (size_t)len)));
}

static V vx_equal_code(V self, V *args) {
  (void)self;
  V r = vx_equal(args[0], args[1]);
  vx_drop(args[0]);
  vx_drop(args[1]);
  return r;
}

static vx_closure vx_equal_closure = {VX_STATIC(VX_CLOSURE), vx_equal_code, 2};
static struct {
  vx_header h;
  V f[1];
} vx_eq_dictionary = {VX_STATIC(VX_CON), {(V)&vx_equal_closure}};
