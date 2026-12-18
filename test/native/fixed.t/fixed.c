#define _POSIX_C_SOURCE 200809L
#include "../abi.h"
#include "host/math.c"

int main(void) {
  char name[256], buffer[16];
  while (fgets(name, sizeof name, stdin)) {
    name[strcspn(name, "\n")] = 0;
    if (!setlocale(LC_NUMERIC, name) || strcmp(localeconv()->decimal_point, ","))
      continue;
    sr_owned_text text = sr_host_fixed(2, 1.25);
    int wrong = text.len != 4 || memcmp(text.data, "1.25", 4);
    free(text.data);
    if (wrong) return 1;
    snprintf(buffer, sizeof buffer, "%.2f", 1.25);
    return strcmp(buffer, "1,25") != 0;
  }
  return 0;
}
