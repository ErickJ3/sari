#define main vx_program_main
#include "unit.c"
#undef main

int main(int argc, char **argv) {
  const char *use = argc > 1 ? argv[1] : "";
  V text = vx_text_of("x", 1);
  V cell = vx_cons(0, text, VX_NIL);
  if (strcmp(use, "child") == 0) vx_drop(text);
  vx_drop(cell);
  if (strcmp(use, "dup") == 0) vx_dup(cell);
  if (strcmp(use, "drop") == 0) vx_drop(cell);
  if (strcmp(use, "read") == 0) vx_dup(VX_F(cell, 0));
  return 0;
}
