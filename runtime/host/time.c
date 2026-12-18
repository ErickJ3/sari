/* Host adapters for the wall clock, the monotonic clock and sleeping. */
#include <errno.h>
#include <stdint.h>
#include <time.h>

static int64_t sr_host_wall_ms(void) {
  struct timespec now;
  clock_gettime(CLOCK_REALTIME, &now);
  return (int64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

static int64_t sr_host_monotonic_ms(void) {
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  return (int64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

/* nanosleep leaves the time still to wait in [rest] when a signal cuts it
   short, so the loop sleeps out the rest. A negative duration fails with
   EINVAL at once. */
static void sr_host_sleep_ms(int64_t millis) {
  struct timespec rest = {(time_t)(millis / 1000),
                          (long)(millis % 1000) * 1000000};
  while (nanosleep(&rest, &rest) == -1 && errno == EINTR) {
  }
}
