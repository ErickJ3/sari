/* The operations of the real handlers borrow their arguments. */

/* SIGPIPE is ignored so that Stdout.write sees EPIPE. Console.print cannot
   return it, so it dies as the signal would have. */
VX_DEF V vx_console_print(V text) {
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

VX_DEF V vx_stdout_write(V text) {
  int error = vx_output(vx_txt(text)->bytes, (size_t)vx_txt(text)->len);
  return vx_stream_result(error, VX_TAG_STDOUT_CLOSED, VX_TAG_STDOUT_FAILED);
}

VX_DEF V vx_stdout_flush(V unit) {
  (void)unit;
  return vx_stream_result(vx_flush(), VX_TAG_STDOUT_CLOSED,
                          VX_TAG_STDOUT_FAILED);
}

VX_DEF V vx_stderr_write(V text) {
  int error = vx_write_all(2, vx_txt(text)->bytes, (size_t)vx_txt(text)->len);
  return vx_stream_result(error, VX_TAG_STDERR_CLOSED, VX_TAG_STDERR_FAILED);
}

VX_DEF V vx_clock_now(V unit) {
  (void)unit;
  struct timeval now;
  gettimeofday(&now, NULL);
  double millis = (double)now.tv_sec * 1000.0 + (double)now.tv_usec / 1000.0;
  return vx_unary(VX_TAG_DURATION, vx_mkint((int64_t)millis));
}

VX_DEF V vx_timer_elapsed(V unit) {
  (void)unit;
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  int64_t millis = (int64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
  return vx_unary(VX_TAG_DURATION, vx_mkint(millis));
}

/* nanosleep leaves the time still to wait in [rest] when a signal cuts it
   short, so the loop sleeps out the rest. */
VX_DEF V vx_timer_sleep(V span) {
  int64_t millis = vx_int(VX_F(span, 0));
  if (millis <= 0) return VX_UNIT;
  struct timespec rest = {(time_t)(millis / 1000),
                          (long)(millis % 1000) * 1000000};
  while (nanosleep(&rest, &rest) == -1 && errno == EINTR) {
  }
  return VX_UNIT;
}

/* A name with = would match the value of another entry of environ: "A=B"
   finds "B=x" in the entry "A=B=x". */
VX_DEF V vx_env_get(V name) {
  vx_text *t = vx_txt(name);
  size_t len = (size_t)t->len;
  if (len == 0 || memchr(t->bytes, '=', len) || memchr(t->bytes, 0, len))
    return VX_ENUM(VX_TAG_NOTHING);
  const char *value = getenv(t->bytes);
  if (!value) return VX_ENUM(VX_TAG_NOTHING);
  size_t value_len = strlen(value);
  if (!vx_valid_utf8((const unsigned char *)value, value_len))
    return VX_ENUM(VX_TAG_NOTHING);
  return vx_unary(VX_TAG_JUST, vx_text_of(value, value_len));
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

/* A descriptor open for reading, or -1 with errno set. A directory opens,
   so it is refused here, as read(2) would only fail later. */
static int vx_open_file(V path) {
  if (!vx_c_path(path)) {
    errno = ENOENT;
    return -1;
  }
  int fd = open(vx_txt(path)->bytes, O_RDONLY | O_CLOEXEC);
  if (fd < 0) return -1;
  struct stat info;
  if (fstat(fd, &info) == 0 && S_ISDIR(info.st_mode)) {
    close(fd);
    errno = EISDIR;
    return -1;
  }
  return fd;
}

/* Reads into *bytes, grown up to size as needed, until it holds size bytes
   or the file ends. 0 or an errno. */
static int vx_read_chunk(int fd, int64_t size, char **bytes, size_t *cap,
                         size_t *len) {
  *len = 0;
  while ((int64_t)*len < size) {
    if (*len == *cap) {
      *cap = (int64_t)(2 * *cap) < size ? 2 * *cap : (size_t)size;
      *bytes = realloc(*bytes, *cap);
      if (!*bytes) vx_abort("voxi: out of memory\n");
    }
    ssize_t got = read(fd, *bytes + *len, *cap - *len);
    if (got < 0) {
      if (errno == EINTR) continue;
      return errno;
    }
    if (got == 0) return 0;
    *len += (size_t)got;
  }
  return 0;
}

/* The whole file into a buffer for the caller to free, or an errno. */
static int vx_read_all(V path, char **bytes, size_t *len) {
  int fd = vx_open_file(path);
  if (fd < 0) return errno;
  size_t cap = 4096;
  *bytes = malloc(cap);
  if (!*bytes) vx_abort("voxi: out of memory\n");
  int error = vx_read_chunk(fd, INT64_MAX, bytes, &cap, len);
  close(fd);
  if (error) free(*bytes);
  return error;
}

VX_DEF V vx_files_read(V path) {
  char *bytes;
  size_t len;
  int error = vx_read_all(path, &bytes, &len);
  if (error) return vx_files_error(error);
  V result;
  if (vx_valid_utf8((const unsigned char *)bytes, len))
    result = vx_unary(VX_TAG_OK, vx_text_of(bytes, len));
  else
    result = vx_unary(VX_TAG_ERR,
                      vx_unary(VX_TAG_FAILED, vx_text_of("not valid UTF-8", 15)));
  free(bytes);
  return result;
}

VX_DEF V vx_files_write(V path, V text) {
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

VX_DEF V vx_blobs_read(V path) {
  char *bytes;
  size_t len;
  int error = vx_read_all(path, &bytes, &len);
  if (error) return vx_files_error(error);
  V result = vx_unary(VX_TAG_OK, vx_bytes_of(bytes, len));
  free(bytes);
  return result;
}

VX_DEF V vx_blobs_fold(V path, V size, V state, V step) {
  int64_t chunk = vx_int(size);
  if (chunk <= 0)
    return vx_unary(VX_TAG_ERR,
                    vx_unary(VX_TAG_FAILED,
                             vx_text_of("chunk size is not positive", 26)));
  int fd = vx_open_file(path);
  if (fd < 0) return vx_files_error(errno);
  size_t cap = chunk < 65536 ? (size_t)chunk : 65536, len;
  char *bytes = malloc(cap);
  if (!bytes) vx_abort("voxi: out of memory\n");
  vx_dup(state);
  int error = 0, stop = 0;
  while (!stop && !(error = vx_read_chunk(fd, chunk, &bytes, &cap, &len)) &&
         len > 0) {
    vx_dup(step);
    V next = vx_call2(step, state, vx_bytes_of(bytes, len));
    stop = vx_tag(next) == VX_TAG_STOP || (int64_t)len < chunk;
    state = VX_F(next, 0);
    vx_dup(state);
    vx_drop(next);
  }
  free(bytes);
  close(fd);
  if (error) {
    vx_drop(state);
    return vx_files_error(error);
  }
  return vx_unary(VX_TAG_OK, state);
}

/* A new hidden file next to the path, .NAME.PID.COUNT.tmp, so that a crash
   that leaves it behind adds no source to a package. Its name goes in
   *temporary, for the caller to free; -1 with errno set on failure. */
static int vx_create_temporary(const char *path, char **temporary) {
  static unsigned long count;
  const char *slash = strrchr(path, '/');
  int directory = slash ? (int)(slash - path + 1) : 0;
  size_t size = strlen(path) + 48;
  *temporary = malloc(size);
  if (!*temporary) vx_abort("voxi: out of memory\n");
  for (;;) {
    snprintf(*temporary, size, "%.*s.%s.%ld.%lu.tmp", directory, path,
             path + directory, (long)getpid(), ++count);
    int fd = open(*temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0666);
    if (fd >= 0 || errno != EEXIST) {
      if (fd < 0) free(*temporary);
      return fd;
    }
  }
}

VX_DEF V vx_blobs_replace(V path, V bytes) {
  if (!vx_c_path(path)) return vx_files_error(ENOENT);
  const char *target = vx_txt(path)->bytes;
  struct stat info;
  int kept = lstat(target, &info) == 0;
  if (kept && S_ISDIR(info.st_mode)) return vx_files_error(EISDIR);
  if (kept && S_ISLNK(info.st_mode))
    return vx_unary(VX_TAG_ERR,
                    vx_unary(VX_TAG_FAILED,
                             vx_text_of("is a symbolic link", 18)));
  if (!kept && errno != ENOENT) return vx_files_error(errno);
  char *temporary;
  int fd = vx_create_temporary(target, &temporary);
  if (fd < 0) return vx_files_error(errno);
  const char *at = vx_txt(bytes)->bytes;
  size_t left = (size_t)vx_txt(bytes)->len;
  int error = 0;
  while (!error && left > 0) {
    ssize_t written = write(fd, at, left);
    if (written < 0) {
      if (errno != EINTR) error = errno;
      continue;
    }
    at += written;
    left -= (size_t)written;
  }
  if (!error && fsync(fd) != 0) error = errno;
  /* After the writes, which clear setuid and setgid for a non-root owner. */
  if (!error && kept && fchmod(fd, info.st_mode & 07777) != 0) error = errno;
  if (close(fd) != 0 && !error) error = errno;
  if (!error && rename(temporary, target) != 0) error = errno;
  if (error) unlink(temporary);
  free(temporary);
  if (error) return vx_files_error(error);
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

VX_DEF V vx_dirs_current(V unit) {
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

VX_DEF V vx_dirs_entries(V path) {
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

VX_DEF V vx_dirs_kind(V path) {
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
VX_DEF V vx_dirs_create(V path) {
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

static V vx_process_failure(const vx_finished *f) {
  const char *message = NULL;
  int problem = vx_process_problem(f, &message);
  if (f->outcome == VX_PROCESS_NO_DIRECTORY)
    return vx_unary(VX_TAG_ERR,
                    vx_unary(VX_TAG_PROCESS_DIRECTORY,
                             problem == VX_PROBLEM_FAILED
                                 ? vx_unary(VX_TAG_FAILED,
                                            vx_text_of(message,
                                                       strlen(message)))
                                 : VX_ENUM(problem == VX_PROBLEM_MISSING
                                               ? VX_TAG_MISSING
                                               : VX_TAG_DENIED)));
  if (problem == VX_PROBLEM_FAILED)
    return vx_unary(VX_TAG_ERR,
                    vx_unary(VX_TAG_PROCESS_FAILED,
                             vx_text_of(message, strlen(message))));
  return vx_unary(VX_TAG_ERR, VX_ENUM(problem == VX_PROBLEM_MISSING
                                          ? VX_TAG_PROCESS_MISSING
                                          : VX_TAG_PROCESS_DENIED));
}

static vx_span vx_span_of(V text) {
  return (vx_span){vx_txt(text)->bytes, (size_t)vx_txt(text)->len};
}

/* The fields of Process.Command, in their declared order. */
VX_DEF V vx_process_run_command(V command) {
  vx_command c;
  c.program = vx_span_of(VX_F(command, 0));
  size_t count = 0;
  for (V l = VX_F(command, 1); l != VX_NIL; l = VX_F(l, 1)) count++;
  vx_span *arguments = vx_process_alloc(count * sizeof *arguments);
  count = 0;
  for (V l = VX_F(command, 1); l != VX_NIL; l = VX_F(l, 1))
    arguments[count++] = vx_span_of(VX_F(l, 0));
  c.arguments = arguments;
  c.argument_count = count;
  vx_span directory;
  c.directory = NULL;
  if (VX_F(command, 2) != VX_ENUM(VX_TAG_NOTHING)) {
    directory = vx_span_of(VX_F(VX_F(command, 2), 0));
    c.directory = &directory;
  }
  V environment = VX_F(command, 3);
  c.inherit = vx_tag(environment) == VX_TAG_INHERIT;
  count = 0;
  for (V l = VX_F(environment, 0); l != VX_NIL; l = VX_F(l, 1)) count++;
  vx_span *names = vx_process_alloc(count * sizeof *names);
  vx_span *values = vx_process_alloc(count * sizeof *values);
  count = 0;
  for (V l = VX_F(environment, 0); l != VX_NIL; l = VX_F(l, 1), count++) {
    names[count] = vx_span_of(VX_F(VX_F(l, 0), 0));
    values[count] = vx_span_of(VX_F(VX_F(l, 0), 1));
  }
  c.names = names;
  c.values = values;
  c.variable_count = count;
  c.input = vx_span_of(VX_F(command, 4));
  c.limit = vx_int(VX_F(command, 5));
  c.deadline = -1;
  if (VX_F(command, 6) != VX_ENUM(VX_TAG_NOTHING)) {
    int64_t millis = vx_int(VX_F(VX_F(VX_F(command, 6), 0), 0));
    c.deadline = millis < 0 ? 0 : millis;
  }
  vx_finished f;
  vx_process_run(&c, &f);
  free(arguments);
  free(names);
  free(values);
  if (f.outcome != VX_PROCESS_RAN) return vx_process_failure(&f);
  V finished = vx_con(0, VX_TAG_FINISHED, 5);
  VX_F(finished, 0) = vx_unary(f.signaled ? VX_TAG_SIGNALED : VX_TAG_EXITED,
                               vx_mkint(f.status));
  VX_F(finished, 1) = vx_bytes_of(f.out.bytes, f.out.length);
  VX_F(finished, 2) = vx_bytes_of(f.err.bytes, f.err.length);
  VX_F(finished, 3) = VX_BOOL(f.truncated);
  VX_F(finished, 4) = VX_BOOL(f.timed_out);
  free(f.out.bytes);
  free(f.err.bytes);
  return vx_unary(VX_TAG_OK, finished);
}

static V vx_stdin_failed(const char *reason) {
  return vx_unary(VX_TAG_ERR, vx_unary(VX_TAG_STDIN_FAILED,
                                       vx_text_of(reason, strlen(reason))));
}

/* A line without its LF, and without a CR right before that LF, as
   vx_text_lines splits. */
VX_DEF V vx_stdin_line(V unit) {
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

VX_DEF vx_closure vx_equal_closure = {VX_STATIC(VX_CLOSURE), vx_equal_code, 2};
VX_DEF vx_dictionary vx_eq_dictionary = {VX_STATIC(VX_CON),
                                         {(V)&vx_equal_closure}};
