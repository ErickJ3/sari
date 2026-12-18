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

/* A name that is not UTF-8, as a Text: printable ASCII stays, a backslash
   doubles and every other byte is \xHH. */
static V vx_unrepresentable(const char *name) {
  static const char prefix[] = "name is not valid UTF-8: ";
  size_t len = strlen(name), used = sizeof prefix - 1;
  char *out = malloc(used + 4 * len + 1);
  if (!out) vx_abort("voxi: out of memory\n");
  memcpy(out, prefix, used);
  for (const unsigned char *b = (const unsigned char *)name; *b; b++) {
    if (*b == '\\') {
      out[used++] = '\\';
      out[used++] = '\\';
    } else if (*b >= ' ' && *b <= '~') {
      out[used++] = (char)*b;
    } else {
      used += (size_t)snprintf(out + used, 5, "\\x%02x", *b);
    }
  }
  V failed = vx_unary(VX_TAG_FAILED, vx_text_of(out, used));
  free(out);
  return vx_unary(VX_TAG_ERR, failed);
}

static V vx_named(const char *name) {
  size_t len = strlen(name);
  if (!vx_valid_utf8((const unsigned char *)name, len))
    return vx_unrepresentable(name);
  return vx_unary(VX_TAG_OK, vx_text_of(name, len));
}

static V vx_dirs_current(V unit) {
  (void)unit;
  char *path = getcwd(NULL, 0);
  if (!path) return vx_files_error(errno);
  V result = vx_named(path);
  free(path);
  return result;
}

static int vx_name_order(const void *a, const void *b) {
  return strcmp(*(char *const *)a, *(char *const *)b);
}

static V vx_dirs_entries(V path) {
  if (!vx_c_path(path)) return vx_files_error(ENOENT);
  DIR *directory = opendir(vx_txt(path)->bytes);
  if (!directory) return vx_files_error(errno);
  size_t count = 0, cap = 16;
  char **names = malloc(cap * sizeof *names);
  if (!names) vx_abort("voxi: out of memory\n");
  int error;
  for (;;) {
    errno = 0;
    struct dirent *entry = readdir(directory);
    if (!entry) {
      error = errno;
      break;
    }
    if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, "..")) continue;
    if (count == cap) {
      cap *= 2;
      names = realloc(names, cap * sizeof *names);
      if (!names) vx_abort("voxi: out of memory\n");
    }
    names[count] = strdup(entry->d_name);
    if (!names[count++]) vx_abort("voxi: out of memory\n");
  }
  closedir(directory);
  qsort(names, count, sizeof *names, vx_name_order);
  V result = error ? vx_files_error(error) : 0;
  V list = VX_NIL, *end = &list;
  for (size_t i = 0; i < count && !result; i++) {
    size_t len = strlen(names[i]);
    if (!vx_valid_utf8((const unsigned char *)names[i], len)) {
      result = vx_unrepresentable(names[i]);
      break;
    }
    V cell = vx_con(0, 0, 2);
    VX_F(cell, 0) = vx_text_of(names[i], len);
    VX_F(cell, 1) = VX_NIL;
    *end = cell;
    end = &VX_F(cell, 1);
  }
  for (size_t i = 0; i < count; i++) free(names[i]);
  free(names);
  if (result) {
    vx_drop(list);
    return result;
  }
  return vx_unary(VX_TAG_OK, list);
}

static V vx_dirs_kind(V path) {
  if (!vx_c_path(path)) return vx_files_error(ENOENT);
  struct stat info;
  if (lstat(vx_txt(path)->bytes, &info) != 0) return vx_files_error(errno);
  int tag = S_ISREG(info.st_mode)   ? VX_TAG_FILE
            : S_ISDIR(info.st_mode) ? VX_TAG_DIRECTORY
            : S_ISLNK(info.st_mode) ? VX_TAG_LINK
                                    : VX_TAG_OTHER;
  return vx_unary(VX_TAG_OK, VX_ENUM(tag));
}

/* 0, or the error of mkdir when the path is not a directory afterwards. */
static int vx_make_directory(const char *path) {
  if (mkdir(path, 0777) == 0) return 0;
  int error = errno;
  struct stat info;
  return stat(path, &info) == 0 && S_ISDIR(info.st_mode) ? 0 : error;
}

/* Each prefix that ends before a slash first, as `mkdir -p` does. */
static V vx_dirs_create(V path) {
  if (!vx_c_path(path)) return vx_files_error(ENOENT);
  size_t len = (size_t)vx_txt(path)->len;
  char *prefix = malloc(len + 1);
  if (!prefix) vx_abort("voxi: out of memory\n");
  memcpy(prefix, vx_txt(path)->bytes, len + 1);
  int error = 0;
  for (size_t i = 1; i < len && !error; i++)
    if (prefix[i] == '/') {
      prefix[i] = 0;
      error = vx_make_directory(prefix);
      prefix[i] = '/';
    }
  if (!error) error = vx_make_directory(prefix);
  free(prefix);
  return error ? vx_files_error(error) : vx_unary(VX_TAG_OK, VX_UNIT);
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
