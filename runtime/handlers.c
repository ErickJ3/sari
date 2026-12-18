/* The operations of the real handlers borrow their arguments. */

/* SIGPIPE is ignored so that Stdout.write sees EPIPE. Console.print cannot
   return it, so it dies as the signal would have. */
SR_DEF V sr_console_print(V text) {
  int error = sr_output(sr_txt(text)->bytes, (size_t)sr_txt(text)->len);
  if (!error) error = sr_output("\n", 1);
  if (error == EPIPE) {
    signal(SIGPIPE, SIG_DFL);
    raise(SIGPIPE);
  }
  return SR_UNIT;
}

static V sr_stream_result(int error, int closed, int failed) {
  if (!error) return sr_unary(SR_TAG_OK, SR_UNIT);
  if (error == EPIPE) return sr_unary(SR_TAG_ERR, SR_ENUM(closed));
  const char *message = strerror(error);
  return sr_unary(SR_TAG_ERR,
                  sr_unary(failed, sr_text_of(message, strlen(message))));
}

SR_DEF V sr_stdout_write(V text) {
  int error = sr_output(sr_txt(text)->bytes, (size_t)sr_txt(text)->len);
  return sr_stream_result(error, SR_TAG_STDOUT_CLOSED, SR_TAG_STDOUT_FAILED);
}

SR_DEF V sr_stdout_flush(V unit) {
  (void)unit;
  return sr_stream_result(sr_flush(), SR_TAG_STDOUT_CLOSED,
                          SR_TAG_STDOUT_FAILED);
}

SR_DEF V sr_stderr_write(V text) {
  int error = sr_write_all(2, sr_txt(text)->bytes, (size_t)sr_txt(text)->len);
  return sr_stream_result(error, SR_TAG_STDERR_CLOSED, SR_TAG_STDERR_FAILED);
}

SR_DEF V sr_clock_now(V unit) {
  (void)unit;
  struct timeval now;
  gettimeofday(&now, NULL);
  double millis = (double)now.tv_sec * 1000.0 + (double)now.tv_usec / 1000.0;
  return sr_unary(SR_TAG_DURATION, sr_mkint((int64_t)millis));
}

SR_DEF V sr_timer_elapsed(V unit) {
  (void)unit;
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  int64_t millis = (int64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
  return sr_unary(SR_TAG_DURATION, sr_mkint(millis));
}

/* nanosleep leaves the time still to wait in [rest] when a signal cuts it
   short, so the loop sleeps out the rest. */
SR_DEF V sr_timer_sleep(V span) {
  int64_t millis = sr_int(SR_F(span, 0));
  if (millis <= 0) return SR_UNIT;
  struct timespec rest = {(time_t)(millis / 1000),
                          (long)(millis % 1000) * 1000000};
  while (nanosleep(&rest, &rest) == -1 && errno == EINTR) {
  }
  return SR_UNIT;
}

/* A name with = would match the value of another entry of environ: "A=B"
   finds "B=x" in the entry "A=B=x". */
SR_DEF V sr_env_get(V name) {
  sr_text *t = sr_txt(name);
  size_t len = (size_t)t->len;
  if (len == 0 || memchr(t->bytes, '=', len) || memchr(t->bytes, 0, len))
    return SR_ENUM(SR_TAG_NOTHING);
  const char *value = getenv(t->bytes);
  if (!value) return SR_ENUM(SR_TAG_NOTHING);
  size_t value_len = strlen(value);
  if (!sr_valid_utf8((const unsigned char *)value, value_len))
    return SR_ENUM(SR_TAG_NOTHING);
  return sr_unary(SR_TAG_JUST, sr_text_of(value, value_len));
}

static V sr_files_problem(int error) {
  switch (error) {
  case ENOENT:
    return SR_ENUM(SR_TAG_MISSING);
  case EACCES:
  case EPERM:
    return SR_ENUM(SR_TAG_DENIED);
  case EISDIR:
    return sr_unary(SR_TAG_FAILED, sr_text_of("is a directory", 14));
  default: {
    const char *message = strerror(error);
    return sr_unary(SR_TAG_FAILED, sr_text_of(message, strlen(message)));
  }
  }
}

static V sr_files_error(int error) {
  return sr_unary(SR_TAG_ERR, sr_files_problem(error));
}

/* A path with a NUL byte names no file, as in OCaml's Unix. */
static int sr_c_path(V path) {
  return memchr(sr_txt(path)->bytes, 0, (size_t)sr_txt(path)->len) == NULL;
}

/* A descriptor open for reading, or -1 with errno set. A directory opens,
   so it is refused here, as read(2) would only fail later. */
static int sr_open_file(V path) {
  if (!sr_c_path(path)) {
    errno = ENOENT;
    return -1;
  }
  int fd = open(sr_txt(path)->bytes, O_RDONLY | O_CLOEXEC);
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
static int sr_read_chunk(int fd, int64_t size, char **bytes, size_t *cap,
                         size_t *len) {
  *len = 0;
  while ((int64_t)*len < size) {
    if (*len == *cap) {
      *cap = (int64_t)(2 * *cap) < size ? 2 * *cap : (size_t)size;
      *bytes = realloc(*bytes, *cap);
      if (!*bytes) sr_abort("sari: out of memory\n");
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
static int sr_read_all(V path, char **bytes, size_t *len) {
  int fd = sr_open_file(path);
  if (fd < 0) return errno;
  size_t cap = 4096;
  *bytes = malloc(cap);
  if (!*bytes) sr_abort("sari: out of memory\n");
  int error = sr_read_chunk(fd, INT64_MAX, bytes, &cap, len);
  close(fd);
  if (error) free(*bytes);
  return error;
}

SR_DEF V sr_files_read(V path) {
  char *bytes;
  size_t len;
  int error = sr_read_all(path, &bytes, &len);
  if (error) return sr_files_error(error);
  V result;
  if (sr_valid_utf8((const unsigned char *)bytes, len))
    result = sr_unary(SR_TAG_OK, sr_text_of(bytes, len));
  else
    result = sr_unary(SR_TAG_ERR,
                      sr_unary(SR_TAG_FAILED, sr_text_of("not valid UTF-8", 15)));
  free(bytes);
  return result;
}

SR_DEF V sr_files_write(V path, V text) {
  if (!sr_c_path(path)) return sr_files_error(ENOENT);
  int fd = open(sr_txt(path)->bytes, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC,
                0666);
  if (fd < 0) return sr_files_error(errno);
  const char *bytes = sr_txt(text)->bytes;
  size_t len = (size_t)sr_txt(text)->len;
  while (len > 0) {
    ssize_t written = write(fd, bytes, len);
    if (written < 0) {
      if (errno == EINTR) continue;
      int error = errno;
      close(fd);
      return sr_files_error(error);
    }
    bytes += written;
    len -= (size_t)written;
  }
  if (close(fd) != 0) return sr_files_error(errno);
  return sr_unary(SR_TAG_OK, SR_UNIT);
}

SR_DEF V sr_blobs_read(V path) {
  char *bytes;
  size_t len;
  int error = sr_read_all(path, &bytes, &len);
  if (error) return sr_files_error(error);
  V result = sr_unary(SR_TAG_OK, sr_bytes_of(bytes, len));
  free(bytes);
  return result;
}

SR_DEF V sr_blobs_fold(V path, V size, V state, V step) {
  int64_t chunk = sr_int(size);
  if (chunk <= 0)
    return sr_unary(SR_TAG_ERR,
                    sr_unary(SR_TAG_FAILED,
                             sr_text_of("chunk size is not positive", 26)));
  int fd = sr_open_file(path);
  if (fd < 0) return sr_files_error(errno);
  size_t cap = chunk < 65536 ? (size_t)chunk : 65536, len;
  char *bytes = malloc(cap);
  if (!bytes) sr_abort("sari: out of memory\n");
  sr_dup(state);
  int error = 0, stop = 0;
  while (!stop && !(error = sr_read_chunk(fd, chunk, &bytes, &cap, &len)) &&
         len > 0) {
    sr_dup(step);
    V next = sr_call2(step, state, sr_bytes_of(bytes, len));
    stop = sr_tag(next) == SR_TAG_STOP || (int64_t)len < chunk;
    state = SR_F(next, 0);
    sr_dup(state);
    sr_drop(next);
  }
  free(bytes);
  close(fd);
  if (error) {
    sr_drop(state);
    return sr_files_error(error);
  }
  return sr_unary(SR_TAG_OK, state);
}

/* A new hidden file next to the path, .NAME.PID.COUNT.tmp, so that a crash
   that leaves it behind adds no source to a package. Its name goes in
   *temporary, for the caller to free; -1 with errno set on failure. */
static int sr_create_temporary(const char *path, char **temporary) {
  static unsigned long count;
  const char *slash = strrchr(path, '/');
  int directory = slash ? (int)(slash - path + 1) : 0;
  size_t size = strlen(path) + 48;
  *temporary = malloc(size);
  if (!*temporary) sr_abort("sari: out of memory\n");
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

SR_DEF V sr_blobs_replace(V path, V bytes) {
  if (!sr_c_path(path)) return sr_files_error(ENOENT);
  const char *target = sr_txt(path)->bytes;
  struct stat info;
  int kept = lstat(target, &info) == 0;
  if (kept && S_ISDIR(info.st_mode)) return sr_files_error(EISDIR);
  if (kept && S_ISLNK(info.st_mode))
    return sr_unary(SR_TAG_ERR,
                    sr_unary(SR_TAG_FAILED,
                             sr_text_of("is a symbolic link", 18)));
  if (!kept && errno != ENOENT) return sr_files_error(errno);
  char *temporary;
  int fd = sr_create_temporary(target, &temporary);
  if (fd < 0) return sr_files_error(errno);
  const char *at = sr_txt(bytes)->bytes;
  size_t left = (size_t)sr_txt(bytes)->len;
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
  if (error) return sr_files_error(error);
  return sr_unary(SR_TAG_OK, SR_UNIT);
}

/* A name that is not UTF-8, as a Text: printable ASCII stays, a backslash
   doubles and every other byte is \xHH. */
static V sr_unrepresentable(const char *name) {
  static const char prefix[] = "name is not valid UTF-8: ";
  size_t len = strlen(name), used = sizeof prefix - 1;
  char *out = malloc(used + 4 * len + 1);
  if (!out) sr_abort("sari: out of memory\n");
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
  V failed = sr_unary(SR_TAG_FAILED, sr_text_of(out, used));
  free(out);
  return sr_unary(SR_TAG_ERR, failed);
}

static V sr_named(const char *name) {
  size_t len = strlen(name);
  if (!sr_valid_utf8((const unsigned char *)name, len))
    return sr_unrepresentable(name);
  return sr_unary(SR_TAG_OK, sr_text_of(name, len));
}

SR_DEF V sr_dirs_current(V unit) {
  (void)unit;
  char *path = getcwd(NULL, 0);
  if (!path) return sr_files_error(errno);
  V result = sr_named(path);
  free(path);
  return result;
}

static int sr_name_order(const void *a, const void *b) {
  return strcmp(*(char *const *)a, *(char *const *)b);
}

SR_DEF V sr_dirs_entries(V path) {
  if (!sr_c_path(path)) return sr_files_error(ENOENT);
  DIR *directory = opendir(sr_txt(path)->bytes);
  if (!directory) return sr_files_error(errno);
  size_t count = 0, cap = 16;
  char **names = malloc(cap * sizeof *names);
  if (!names) sr_abort("sari: out of memory\n");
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
      if (!names) sr_abort("sari: out of memory\n");
    }
    names[count] = strdup(entry->d_name);
    if (!names[count++]) sr_abort("sari: out of memory\n");
  }
  closedir(directory);
  qsort(names, count, sizeof *names, sr_name_order);
  V result = error ? sr_files_error(error) : 0;
  V list = SR_NIL, *end = &list;
  for (size_t i = 0; i < count && !result; i++) {
    size_t len = strlen(names[i]);
    if (!sr_valid_utf8((const unsigned char *)names[i], len)) {
      result = sr_unrepresentable(names[i]);
      break;
    }
    V cell = sr_con(0, 0, 2);
    SR_F(cell, 0) = sr_text_of(names[i], len);
    SR_F(cell, 1) = SR_NIL;
    *end = cell;
    end = &SR_F(cell, 1);
  }
  for (size_t i = 0; i < count; i++) free(names[i]);
  free(names);
  if (result) {
    sr_drop(list);
    return result;
  }
  return sr_unary(SR_TAG_OK, list);
}

SR_DEF V sr_dirs_kind(V path) {
  if (!sr_c_path(path)) return sr_files_error(ENOENT);
  struct stat info;
  if (lstat(sr_txt(path)->bytes, &info) != 0) return sr_files_error(errno);
  int tag = S_ISREG(info.st_mode)   ? SR_TAG_FILE
            : S_ISDIR(info.st_mode) ? SR_TAG_DIRECTORY
            : S_ISLNK(info.st_mode) ? SR_TAG_LINK
                                    : SR_TAG_OTHER;
  return sr_unary(SR_TAG_OK, SR_ENUM(tag));
}

/* 0, or the error of mkdir when the path is not a directory afterwards. */
static int sr_make_directory(const char *path) {
  if (mkdir(path, 0777) == 0) return 0;
  int error = errno;
  struct stat info;
  return stat(path, &info) == 0 && S_ISDIR(info.st_mode) ? 0 : error;
}

/* Each prefix that ends before a slash first, as `mkdir -p` does. */
SR_DEF V sr_dirs_create(V path) {
  if (!sr_c_path(path)) return sr_files_error(ENOENT);
  size_t len = (size_t)sr_txt(path)->len;
  char *prefix = malloc(len + 1);
  if (!prefix) sr_abort("sari: out of memory\n");
  memcpy(prefix, sr_txt(path)->bytes, len + 1);
  int error = 0;
  for (size_t i = 1; i < len && !error; i++)
    if (prefix[i] == '/') {
      prefix[i] = 0;
      error = sr_make_directory(prefix);
      prefix[i] = '/';
    }
  if (!error) error = sr_make_directory(prefix);
  free(prefix);
  return error ? sr_files_error(error) : sr_unary(SR_TAG_OK, SR_UNIT);
}

static V sr_process_failure(const sr_finished *f) {
  const char *message = NULL;
  int problem = sr_process_problem(f, &message);
  if (f->outcome == SR_PROCESS_NO_DIRECTORY)
    return sr_unary(SR_TAG_ERR,
                    sr_unary(SR_TAG_PROCESS_DIRECTORY,
                             problem == SR_PROBLEM_FAILED
                                 ? sr_unary(SR_TAG_FAILED,
                                            sr_text_of(message,
                                                       strlen(message)))
                                 : SR_ENUM(problem == SR_PROBLEM_MISSING
                                               ? SR_TAG_MISSING
                                               : SR_TAG_DENIED)));
  if (problem == SR_PROBLEM_FAILED)
    return sr_unary(SR_TAG_ERR,
                    sr_unary(SR_TAG_PROCESS_FAILED,
                             sr_text_of(message, strlen(message))));
  return sr_unary(SR_TAG_ERR, SR_ENUM(problem == SR_PROBLEM_MISSING
                                          ? SR_TAG_PROCESS_MISSING
                                          : SR_TAG_PROCESS_DENIED));
}

static sr_span sr_span_of(V text) {
  return (sr_span){sr_txt(text)->bytes, (size_t)sr_txt(text)->len};
}

/* The fields of Process.Command, in their declared order. */
SR_DEF V sr_process_run_command(V command) {
  sr_command c;
  c.program = sr_span_of(SR_F(command, 0));
  size_t count = 0;
  for (V l = SR_F(command, 1); l != SR_NIL; l = SR_F(l, 1)) count++;
  sr_span *arguments = sr_process_alloc(count * sizeof *arguments);
  count = 0;
  for (V l = SR_F(command, 1); l != SR_NIL; l = SR_F(l, 1))
    arguments[count++] = sr_span_of(SR_F(l, 0));
  c.arguments = arguments;
  c.argument_count = count;
  sr_span directory;
  c.directory = NULL;
  if (SR_F(command, 2) != SR_ENUM(SR_TAG_NOTHING)) {
    directory = sr_span_of(SR_F(SR_F(command, 2), 0));
    c.directory = &directory;
  }
  V environment = SR_F(command, 3);
  c.inherit = sr_tag(environment) == SR_TAG_INHERIT;
  count = 0;
  for (V l = SR_F(environment, 0); l != SR_NIL; l = SR_F(l, 1)) count++;
  sr_span *names = sr_process_alloc(count * sizeof *names);
  sr_span *values = sr_process_alloc(count * sizeof *values);
  count = 0;
  for (V l = SR_F(environment, 0); l != SR_NIL; l = SR_F(l, 1), count++) {
    names[count] = sr_span_of(SR_F(SR_F(l, 0), 0));
    values[count] = sr_span_of(SR_F(SR_F(l, 0), 1));
  }
  c.names = names;
  c.values = values;
  c.variable_count = count;
  c.input = sr_span_of(SR_F(command, 4));
  c.limit = sr_int(SR_F(command, 5));
  c.deadline = -1;
  if (SR_F(command, 6) != SR_ENUM(SR_TAG_NOTHING)) {
    int64_t millis = sr_int(SR_F(SR_F(SR_F(command, 6), 0), 0));
    c.deadline = millis < 0 ? 0 : millis;
  }
  c.discard_stdout = SR_F(command, 7) == SR_ENUM(SR_TAG_DISCARD);
  c.discard_stderr = SR_F(command, 8) == SR_ENUM(SR_TAG_DISCARD);
  sr_finished f;
  sr_process_run(&c, &f);
  free(arguments);
  free(names);
  free(values);
  if (f.outcome != SR_PROCESS_RAN) return sr_process_failure(&f);
  V finished = sr_con(0, SR_TAG_FINISHED, 6);
  SR_F(finished, 0) = sr_unary(f.signaled ? SR_TAG_SIGNALED : SR_TAG_EXITED,
                               sr_mkint(f.status));
  SR_F(finished, 1) = sr_bytes_of(f.out.bytes, f.out.length);
  SR_F(finished, 2) = sr_bytes_of(f.err.bytes, f.err.length);
  SR_F(finished, 3) = SR_BOOL(f.truncated);
  SR_F(finished, 4) = SR_BOOL(f.timed_out);
  V usage = sr_con(0, SR_TAG_USAGE, 8);
  SR_F(usage, 0) = sr_unary(SR_TAG_DURATION, sr_mkint(f.wall));
  SR_F(usage, 1) = sr_unary(SR_TAG_DURATION, sr_mkint(f.user));
  SR_F(usage, 2) = sr_unary(SR_TAG_DURATION, sr_mkint(f.system));
  SR_F(usage, 3) = sr_mkint(f.peak_bytes);
  SR_F(usage, 4) = sr_mkint(f.minor_faults);
  SR_F(usage, 5) = sr_mkint(f.major_faults);
  SR_F(usage, 6) = sr_mkint(f.voluntary_switches);
  SR_F(usage, 7) = sr_mkint(f.involuntary_switches);
  SR_F(finished, 5) = usage;
  free(f.out.bytes);
  free(f.err.bytes);
  return sr_unary(SR_TAG_OK, finished);
}

static V sr_stdin_failed(const char *reason) {
  return sr_unary(SR_TAG_ERR, sr_unary(SR_TAG_STDIN_FAILED,
                                       sr_text_of(reason, strlen(reason))));
}

/* A line without its LF, and without a CR right before that LF, as
   sr_text_lines splits. */
SR_DEF V sr_stdin_line(V unit) {
  (void)unit;
  static char *line;
  static size_t cap;
  ssize_t len = getline(&line, &cap, stdin);
  if (len < 0) {
    if (feof(stdin)) return sr_unary(SR_TAG_OK, SR_ENUM(SR_TAG_NOTHING));
    if (errno == ENOMEM) sr_abort("sari: out of memory\n");
    V failed = sr_stdin_failed(strerror(errno));
    clearerr(stdin);
    return failed;
  }
  if (len > 0 && line[len - 1] == '\n' && --len > 0 && line[len - 1] == '\r')
    len--;
  if (!sr_valid_utf8((const unsigned char *)line, (size_t)len))
    return sr_stdin_failed("not valid UTF-8");
  return sr_unary(SR_TAG_OK, sr_just(sr_text_of(line, (size_t)len)));
}

static V sr_equal_code(V self, V *args) {
  (void)self;
  V r = sr_equal(args[0], args[1]);
  sr_drop(args[0]);
  sr_drop(args[1]);
  return r;
}

SR_DEF sr_closure sr_equal_closure = {SR_STATIC(SR_CLOSURE), sr_equal_code, 2};
SR_DEF sr_dictionary sr_eq_dictionary = {SR_STATIC(SR_CON),
                                         {(V)&sr_equal_closure}};
