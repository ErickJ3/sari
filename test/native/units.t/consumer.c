#include "runtime.h"

static V add_code(V self, V *args) {
  (void)self;
  return sr_int_add(args[0], args[1]);
}

static sr_closure add = {SR_STATIC(SR_CLOSURE), add_code, 2};

/* Returns a pending tail call, which sr_list_fold runs in the owner unit. */
static V step_code(V self, V *args) {
  (void)self;
  return sr_tail((V)&add, 2, args);
}

static sr_closure step = {SR_STATIC(SR_CLOSURE), step_code, 2};

static V entry(V arguments) {
  SR_CHECK_STACK();
  V items = SR_NIL;
  for (int64_t i = 1000; i >= 1; i--) items = sr_cons(0, sr_mkint(i), items);
  V total = sr_list_fold((V)&step, sr_mkint(0), items);
  V shown = sr_show_int(total);
  sr_console_print(shown);
  sr_drop(shown);
  sr_drop(arguments);
  return SR_UNIT;
}

int main(int argc, char **argv) { return sr_main(argc, argv, entry); }
