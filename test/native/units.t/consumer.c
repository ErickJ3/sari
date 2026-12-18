#include "shared.h"

static V add_code(V self, V *args) {
  (void)self;
  return vx_int_add(args[0], args[1]);
}

static vx_closure add = {VX_STATIC(VX_CLOSURE), add_code, 2};

/* Returns a pending tail call, which vx_list_fold runs in the owner unit. */
static V step_code(V self, V *args) {
  (void)self;
  return vx_tail((V)&add, 2, args);
}

static vx_closure step = {VX_STATIC(VX_CLOSURE), step_code, 2};

static V entry(V arguments) {
  VX_CHECK_STACK();
  V items = VX_NIL;
  for (int64_t i = 1000; i >= 1; i--) items = vx_cons(0, vx_mkint(i), items);
  V total = vx_list_fold((V)&step, vx_mkint(0), items);
  V shown = vx_show_int(total);
  vx_console_print(shown);
  vx_drop(shown);
  vx_drop(arguments);
  return VX_UNIT;
}

int main(int argc, char **argv) { return vx_main(argc, argv, entry); }
