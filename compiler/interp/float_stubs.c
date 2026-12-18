#include <caml/alloc.h>
#include <caml/mlvalues.h>
#include "fixed.h"

CAMLprim value sari_float_fixed(value places, value x) {
  char buffer[SR_FIXED_SIZE];
  int len = sr_format_fixed(buffer, Int64_val(places), Double_val(x));
  return caml_alloc_initialized_string(len, buffer);
}
