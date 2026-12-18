#define main vx_program_main
#include UNIT
#undef main

static void report(const char *what, V freed, V next) {
  printf("%s: %s\n", what, freed == next ? "same cell" : "another cell");
}

static void size(const char *what, V v) {
  printf("%s: %zu words\n", what, vx_cell_size((vx_header *)v) / sizeof(V));
}

int main(void) {
  size("constructor without fields", vx_con(0, 1, 0));
  size("five-field constructor", vx_con(0, 1, 5));
  size("300-field constructor", vx_con(0, 1, 300));
  size("closure capturing 2", vx_closure_new(0, 1, 2));
  size("boxed int", vx_box_int(INT64_MAX));
  size("float", vx_mkfloat(1.5));
  V cell = vx_cons(0, VX_INT_IMM(1), VX_NIL);
  vx_drop(cell);
  report("list cell, then closure", cell, vx_closure_new(0, 1, 0));
  V f = vx_mkfloat(1.5);
  vx_drop(f);
  report("float, then boxed int", f, vx_box_int(INT64_MAX));
  return 0;
}
