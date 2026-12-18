#define CAML_NAME_SPACE
#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>

#include "http.c"

/* Returns the [Handlers.http] of one GET of [url]. */
value voxi_http_get(value url) {
  CAMLparam1(url);
  CAMLlocal2(result, text);
  vx_http_result got;
  vx_http_get(String_val(url), caml_string_length(url), &got);
  switch (got.outcome) {
  case VX_HTTP_TIMEOUT:
    CAMLreturn(Val_int(0));
  case VX_HTTP_REFUSED:
    text = caml_copy_string(got.reason);
    result = caml_alloc_small(1, 1);
    Field(result, 0) = text;
    CAMLreturn(result);
  case VX_HTTP_NO_MEMORY:
    caml_raise_out_of_memory();
  }
  text = caml_alloc_initialized_string(got.length, got.body);
  free(got.body);
  result = caml_alloc_small(2, 0);
  Field(result, 0) = Val_long(got.code);
  Field(result, 1) = text;
  CAMLreturn(result);
}
