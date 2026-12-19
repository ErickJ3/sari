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

SR_DEF V sr_blobs_write(V path, V text) {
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
