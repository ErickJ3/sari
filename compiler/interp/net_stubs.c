#define CAML_NAME_SPACE
#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>

#include "http.c"

/* The [Handlers.http] of the result, whose body it frees. */
static value voxi_http_value(vx_http_result *got) {
  CAMLparam0();
  CAMLlocal2(result, text);
  switch (got->outcome) {
  case VX_HTTP_TIMEOUT:
    CAMLreturn(Val_int(0));
  case VX_HTTP_REFUSED:
    text = caml_copy_string(got->reason);
    result = caml_alloc_small(1, 1);
    Field(result, 0) = text;
    CAMLreturn(result);
  }
  text = caml_alloc_initialized_string(got->length, got->body);
  free(got->body);
  result = caml_alloc_small(2, 0);
  Field(result, 0) = Val_long(got->code);
  Field(result, 1) = text;
  CAMLreturn(result);
}

/* Returns the [Handlers.http] of one GET of [url]. */
value voxi_http_get(value url) {
  CAMLparam1(url);
  vx_http_result got;
  vx_http_get(String_val(url), caml_string_length(url), vx_http_timeout(),
              &got);
  if (got.outcome == VX_HTTP_NO_MEMORY) caml_raise_out_of_memory();
  CAMLreturn(voxi_http_value(&got));
}

/* Returns the [Handlers.http] array of the GETs of [urls], in their order:
   vx_http_get_all with a [deadline] in milliseconds, or none if negative. */
value voxi_http_get_all(value urls, value limit, value deadline) {
  CAMLparam3(urls, limit, deadline);
  CAMLlocal2(results, one);
  size_t count = Wosize_val(urls);
  vx_http_request *each = malloc((count ? count : 1) * sizeof *each);
  vx_http_result *got = malloc((count ? count : 1) * sizeof *got);
  if (!each || !got) {
    free(each);
    free(got);
    caml_raise_out_of_memory();
  }
  /* Nothing allocates on the OCaml heap until the transfers are done, so the
     URLs stay where they are. */
  for (size_t i = 0; i < count; i++) {
    each[i].url = String_val(Field(urls, i));
    each[i].length = caml_string_length(Field(urls, i));
  }
  vx_http_get_all(each, count, Long_val(limit), Long_val(deadline), got);
  free(each);
  int no_memory = 0;
  for (size_t i = 0; i < count; i++)
    no_memory |= got[i].outcome == VX_HTTP_NO_MEMORY;
  if (no_memory) {
    for (size_t i = 0; i < count; i++)
      if (got[i].outcome == VX_HTTP_RESPONSE) free(got[i].body);
    free(got);
    caml_raise_out_of_memory();
  }
  results = caml_alloc_tuple(count);
  for (size_t i = 0; i < count; i++) {
    one = voxi_http_value(&got[i]);
    Store_field(results, i, one);
  }
  free(got);
  CAMLreturn(results);
}
