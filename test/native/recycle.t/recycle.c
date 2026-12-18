#define main sr_program_main
#include UNIT
#undef main

static void report(const char *what, V freed, V next) {
  printf("%s: %s\n", what, freed == next ? "same cell" : "another cell");
}

static void size(const char *what, V v) {
  printf("%s: %zu words\n", what, sr_cell_size((sr_header *)v) / sizeof(V));
}

int main(void) {
  size("constructor without fields", sr_con(0, 1, 0));
  size("five-field constructor", sr_con(0, 1, 5));
  size("300-field constructor", sr_con(0, 1, 300));
  size("closure capturing 2", sr_closure_new(0, 1, 2));
  size("boxed int", sr_box_int(INT64_MAX));
  size("float", sr_mkfloat(1.5));
  V cell = sr_cons(0, SR_INT_IMM(1), SR_NIL);
  sr_drop(cell);
  report("list cell, then closure", cell, sr_closure_new(0, 1, 0));
  V f = sr_mkfloat(1.5);
  sr_drop(f);
  report("float, then boxed int", f, sr_box_int(INT64_MAX));
  return 0;
}
