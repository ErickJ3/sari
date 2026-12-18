#define main sr_program_main
#include "unit.c"
#undef main

int main(int argc, char **argv) {
  const char *use = argc > 1 ? argv[1] : "";
  V text = sr_text_of("x", 1);
  V cell = sr_cons(0, text, SR_NIL);
  if (strcmp(use, "child") == 0) sr_drop(text);
  sr_drop(cell);
  if (strcmp(use, "dup") == 0) sr_dup(cell);
  if (strcmp(use, "drop") == 0) sr_drop(cell);
  if (strcmp(use, "read") == 0) sr_dup(SR_F(cell, 0));
  return 0;
}
