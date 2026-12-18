/* Host adapter for the environment variables. */
#include <stdlib.h>
#include <string.h>

/* getenv takes the name as a C string, which a zero byte would cut short,
   so a name with one is unset. The value is copied before anything else
   can change the environment. */
static sr_owned_bytes sr_host_getenv(sr_in_text name) {
  sr_owned_bytes unset = {NULL, 0};
  if (memchr(name.data, 0, name.len)) return unset;
  char *key = malloc(name.len + 1);
  if (!key) return (sr_owned_bytes){NULL, 1};
  memcpy(key, name.data, name.len);
  key[name.len] = 0;
  const char *value = getenv(key);
  free(key);
  if (!value) return unset;
  size_t len = strlen(value);
  unsigned char *data = malloc(len ? len : 1);
  if (!data) return (sr_owned_bytes){NULL, len ? len : 1};
  memcpy(data, value, len);
  return (sr_owned_bytes){data, len};
}
