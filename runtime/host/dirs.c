#include "paths.h"
#include <dirent.h>

static sr_result_bytes_files__failure sr_host_current(void) {
  size_t cap = 256;
  for (;;) {
    char *path = malloc(cap);
    if (!path) break;
    if (getcwd(path, cap))
      return (sr_result_bytes_files__failure){
          .ok = {(unsigned char *)path, strlen(path)}};
    int error = errno;
    free(path);
    if (error != ERANGE)
      return (sr_result_bytes_files__failure){
          .tag = SR_FOREIGN_ERR, .err = sr_host_files_failure(error)};
    if (cap > SIZE_MAX / 2) break;
    cap *= 2;
  }
  return (sr_result_bytes_files__failure){
      .tag = SR_FOREIGN_ERR, .err = sr_host_files_no_memory};
}

static int sr_host_name_order(const void *a, const void *b) {
  const sr_owned_bytes *left = a, *right = b;
  return strcmp((const char *)left->data, (const char *)right->data);
}

static sr_result_vector_bytes_files__failure sr_host_entries(sr_in_text path) {
  int error;
  char *name = sr_host_files_path(path, &error);
  DIR *dir = name ? opendir(name) : NULL;
  if (name && !dir) error = errno;
  free(name);
  if (!dir) goto failed;

  size_t cap = 1024, count = 0, used = 0;
  unsigned char *block = malloc(cap);
  if (!block) goto exhausted;
  for (;;) {
    errno = 0;
    struct dirent *entry = readdir(dir);
    if (!entry) {
      error = errno;
      break;
    }
    if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, "..")) continue;
    size_t len = strlen(entry->d_name) + 1;
    if (len > SIZE_MAX - used ||
        count >= (SIZE_MAX - used - len) / sizeof(sr_owned_bytes))
      goto exhausted;
    size_t need = used + len + (count + 1) * sizeof(sr_owned_bytes);
    if (need > cap) {
      cap = need > SIZE_MAX / 2 ? need : need * 2;
      unsigned char *grown = realloc(block, cap);
      if (!grown) goto exhausted;
      block = grown;
    }
    memcpy(block + used, entry->d_name, len);
    used += len;
    count++;
  }
  closedir(dir);
  if (error) {
    free(block);
    goto failed;
  }
  /* Form views only after the last realloc, in the same block as the names. */
  sr_owned_bytes *names = (sr_owned_bytes *)block;
  unsigned char *at = block + count * sizeof *names;
  memmove(at, block, used);
  for (size_t i = 0; i < count; i++) {
    size_t len = strlen((const char *)at);
    names[i] = (sr_owned_bytes){at, len};
    at += len + 1;
  }
  qsort(names, count, sizeof *names, sr_host_name_order);
  return (sr_result_vector_bytes_files__failure){.ok = {names, count}};

exhausted:
  free(block);
  closedir(dir);
  error = 0;
failed:
  return (sr_result_vector_bytes_files__failure){
      .tag = SR_FOREIGN_ERR,
      .err = error ? sr_host_files_failure(error) : sr_host_files_no_memory};
}

static sr_result_files__status_files__failure sr_host_kind(sr_in_text path) {
  int error;
  char *name = sr_host_files_path(path, &error);
  struct stat info;
  if (name && lstat(name, &info) == 0) {
    free(name);
    return (sr_result_files__status_files__failure){
        .ok = {.f_regular = S_ISREG(info.st_mode),
               .f_directory = S_ISDIR(info.st_mode),
               .f_link = S_ISLNK(info.st_mode)}};
  }
  if (name) error = errno;
  free(name);
  return (sr_result_files__status_files__failure){
      .tag = SR_FOREIGN_ERR,
      .err = error ? sr_host_files_failure(error) : sr_host_files_no_memory};
}

static int sr_host_mkdir(const char *path) {
  if (mkdir(path, 0777) == 0) return 0;
  int error = errno;
  struct stat info;
  return stat(path, &info) == 0 && S_ISDIR(info.st_mode) ? 0 : error;
}

static sr_result_unit_files__failure sr_host_create(sr_in_text path) {
  int error;
  char *prefix = sr_host_files_path(path, &error);
  if (prefix) {
    for (size_t i = 1; i < path.len && !error; i++)
      if (prefix[i] == '/') {
        prefix[i] = 0;
        error = sr_host_mkdir(prefix);
        prefix[i] = '/';
      }
    if (!error) error = sr_host_mkdir(prefix);
    free(prefix);
    if (!error) return (sr_result_unit_files__failure){.tag = SR_FOREIGN_OK};
  }
  return (sr_result_unit_files__failure){
      .tag = SR_FOREIGN_ERR,
      .err = error ? sr_host_files_failure(error) : sr_host_files_no_memory};
}
