#include <dirent.h>
#include <errno.h>
#include <stddef.h>

static struct dirent *sr_test_entry(DIR *dir) {
  static int count;
  if (count == 10) {
    count = 0;
    errno = EIO;
    return NULL;
  }
  count++;
  return readdir(dir);
}

#define readdir sr_test_entry
