#define main vx_program_main
#include UNIT
#undef main

static void report(const char *what, V freed, V next) {
  printf("%s: %s\n", what, freed == next ? "same cell" : "another cell");
}

int main(void) {
  V cell = vx_cons(0, VX_INT_IMM(1), VX_NIL);
  vx_drop(cell);
  report("list cell, then closure", cell, vx_closure_new(0, 1, 0));
  V f = vx_mkfloat(1.5);
  vx_drop(f);
  report("float, then boxed int", f, vx_box_int(INT64_MAX));
  return 0;
}
