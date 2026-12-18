#define _POSIX_C_SOURCE 200809L
#include "fixed.h"
#include <string.h>

int main(void) {
  char name[256], buffer[SR_FIXED_SIZE];
  while (fgets(name, sizeof name, stdin)) {
    name[strcspn(name, "\n")] = 0;
    if (!setlocale(LC_NUMERIC, name) || strcmp(localeconv()->decimal_point, ","))
      continue;
    if (sr_format_fixed(buffer, 2, 1.25) != 4 || strcmp(buffer, "1.25"))
      return 1;
    snprintf(buffer, sizeof buffer, "%.2f", 1.25);
    return strcmp(buffer, "1,25") != 0;
  }
  return 0;
}
