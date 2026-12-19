/* Host adapter for reading and writing whole files. */
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static sr_files_failure sr_host_files_failure(int error) {
  switch (error) {
  case ENOENT:
    return (sr_files_failure){.tag = SR_FILES_FAILURE_ABSENT};
  case EACCES:
  case EPERM:
    return (sr_files_failure){.tag = SR_FILES_FAILURE_FORBIDDEN};
  case EISDIR:
    return (sr_files_failure){.tag = SR_FILES_FAILURE_DIRECTORY};
  default: {
    const char *message = strerror(error);
    size_t len = strlen(message);
    char *data = malloc(len ? len : 1);
    if (data) memcpy(data, message, len);
    return (sr_files_failure){.tag = SR_FILES_FAILURE_OTHER,
                              .other = {data, data ? len : 1}};
  }
  }
}

/* An Other whose message could not be allocated, which aborts the run. */
static const sr_files_failure sr_host_files_no_memory = {
    .tag = SR_FILES_FAILURE_OTHER, .other = {NULL, 1}};

/* The path as a C string for the caller to free. A path with a zero byte
   names no file: NULL with *error ENOENT. A failed copy: NULL and 0. */
static char *sr_host_files_path(sr_in_text path, int *error) {
  *error = 0;
  if (memchr(path.data, 0, path.len)) {
    *error = ENOENT;
    return NULL;
  }
  char *name = malloc(path.len + 1);
  if (!name) return NULL;
  memcpy(name, path.data, path.len);
  name[path.len] = 0;
  return name;
}

/* A descriptor open for reading, or -1 with *error set. A directory opens,
   so it is refused here, as read(2) would only fail later. */
static int sr_host_files_open(sr_in_text path, int *error) {
  char *name = sr_host_files_path(path, error);
  if (!name) return -1;
  int fd = open(name, O_RDONLY | O_CLOEXEC);
  *error = fd < 0 ? errno : 0;
  free(name);
  struct stat info;
  if (fd >= 0 && fstat(fd, &info) == 0 && S_ISDIR(info.st_mode)) {
    close(fd);
    *error = EISDIR;
    return -1;
  }
  return fd;
}

static sr_result_bytes_files_failure sr_host_read_failed(int error) {
  return (sr_result_bytes_files_failure){
      .tag = SR_FOREIGN_ERR,
      .err = error ? sr_host_files_failure(error) : sr_host_files_no_memory};
}

/* The buffer starts at the size of a regular file, one byte more so that
   the read that finds the end needs no larger one. */
static sr_result_bytes_files_failure sr_host_read_file(sr_in_text path) {
  int error;
  int fd = sr_host_files_open(path, &error);
  if (fd < 0) return sr_host_read_failed(error);
  struct stat info;
  size_t cap = 4096;
  if (fstat(fd, &info) == 0 && S_ISREG(info.st_mode) && info.st_size > 0 &&
      (uintmax_t)info.st_size < SIZE_MAX)
    cap = (size_t)info.st_size + 1;
  unsigned char *data = malloc(cap);
  size_t len = 0;
  while (data) {
    if (len == cap) {
      unsigned char *grown = cap <= SIZE_MAX / 2 ? realloc(data, 2 * cap) : NULL;
      if (!grown) {
        free(data);
        data = NULL;
        break;
      }
      data = grown;
      cap *= 2;
    }
    ssize_t got = read(fd, data + len, cap - len);
    if (got < 0) {
      if (errno == EINTR) continue;
      error = errno;
      free(data);
      close(fd);
      return sr_host_read_failed(error);
    }
    if (got == 0) break;
    len += (size_t)got;
  }
  close(fd);
  return (sr_result_bytes_files_failure){
      .tag = SR_FOREIGN_OK, .ok = {data, data ? len : 1}};
}

static sr_result_unit_files_failure sr_host_write_failed(int error) {
  return (sr_result_unit_files_failure){
      .tag = SR_FOREIGN_ERR,
      .err = error ? sr_host_files_failure(error) : sr_host_files_no_memory};
}

static sr_result_unit_files_failure sr_host_write_file(sr_in_text path,
                                                       sr_in_text text) {
  int error;
  char *name = sr_host_files_path(path, &error);
  if (!name) return sr_host_write_failed(error);
  int fd = open(name, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0666);
  error = fd < 0 ? errno : 0;
  free(name);
  if (fd < 0) return sr_host_write_failed(error);
  const char *at = text.data;
  size_t left = text.len;
  while (left > 0) {
    ssize_t written = write(fd, at, left);
    if (written < 0) {
      if (errno == EINTR) continue;
      error = errno;
      close(fd);
      return sr_host_write_failed(error);
    }
    at += written;
    left -= (size_t)written;
  }
  if (close(fd) != 0) return sr_host_write_failed(errno);
  return (sr_result_unit_files_failure){.tag = SR_FOREIGN_OK};
}
