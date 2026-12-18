/* Adapters over borrowed text and bytes that return owned buffers. */
#include <stdlib.h>
#include <string.h>

/* The text, then the bytes. */
static sr_owned_bytes sr_host_join(sr_in_text text, sr_in_bytes bytes) {
  size_t len = text.len + bytes.len;
  unsigned char *data = len ? malloc(len) : NULL;
  if (len && !data) return (sr_owned_bytes){NULL, len};
  if (len) {
    memcpy(data, text.data, text.len);
    memcpy(data + text.len, bytes.data, bytes.len);
  }
  return (sr_owned_bytes){data, len};
}

/* Nothing for "none", NULL with a length for "oom", the bytes as text
   otherwise, so "\xff" is a defect. */
static sr_owned_text sr_host_find(sr_in_bytes key) {
  if (key.len == 4 && !memcmp(key.data, "none", 4))
    return (sr_owned_text){NULL, 0};
  if (key.len == 3 && !memcmp(key.data, "oom", 3))
    return (sr_owned_text){NULL, 1};
  char *data = malloc(key.len ? key.len : 1);
  if (!data) return (sr_owned_text){NULL, 1};
  memcpy(data, key.data, key.len);
  return (sr_owned_text){data, key.len};
}

/* The zero bytes in both. */
static int64_t sr_host_zeros(sr_in_text text, sr_in_bytes bytes) {
  int64_t zeros = 0;
  for (size_t i = 0; i < text.len; i++) zeros += !text.data[i];
  for (size_t i = 0; i < bytes.len; i++) zeros += !bytes.data[i];
  return zeros;
}
