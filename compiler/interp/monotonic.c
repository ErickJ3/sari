#include <time.h>

#include <caml/mlvalues.h>

value voxi_monotonic_millis(value unit) {
  (void)unit;
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  return Val_long((long)now.tv_sec * 1000 + now.tv_nsec / 1000000);
}
