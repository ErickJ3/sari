#ifndef SR_HOST_PATHS_H
#define SR_HOST_PATHS_H
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static sr_files__failure sr_host_files_failure(int error) {
  switch (error) {
  case ENOENT:
    return (sr_files__failure){.tag = SR_FILES__FAILURE_ABSENT};
  case EACCES:
  case EPERM:
    return (sr_files__failure){.tag = SR_FILES__FAILURE_FORBIDDEN};
  case EISDIR:
    return (sr_files__failure){.tag = SR_FILES__FAILURE_DIRECTORY};
  default: {
    const char *message = strerror(error);
    size_t len = strlen(message);
    char *data = malloc(len ? len : 1);
    if (data) memcpy(data, message, len);
    return (sr_files__failure){.tag = SR_FILES__FAILURE_OTHER,
                               .c_other = {data, data ? len : 1}};
  }
  }
}

/* An Other whose message could not be allocated, which aborts the run. */
static const sr_files__failure sr_host_files_no_memory = {
    .tag = SR_FILES__FAILURE_OTHER, .c_other = {NULL, 1}};

/* The path as a C string for the caller to free. A path with a zero byte
   names no file: NULL with *error ENOENT. A failed copy: NULL and 0. */
static char *sr_host_files_path(sr_in_text path, int *error) {
  *error = 0;
  if (path.len == SIZE_MAX) return NULL;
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

#endif
