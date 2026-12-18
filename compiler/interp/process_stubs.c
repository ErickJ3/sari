#define CAML_NAME_SPACE
#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <stdio.h>
#include <stdlib.h>

/* The child is still running when memory runs out, so the interpreter
   cannot raise Out_of_memory here. */
static void vx_abort(const char *message) {
  fputs(message, stderr);
  exit(2);
}

#include "process.c"

static vx_span vx_span_of(value text) {
  return (vx_span){String_val(text), caml_string_length(text)};
}

static value vx_problem(const vx_finished *f) {
  CAMLparam0();
  CAMLlocal2(result, text);
  const char *message = NULL;
  int problem = vx_process_problem(f, &message);
  if (problem != VX_PROBLEM_FAILED) CAMLreturn(Val_int(problem));
  text = caml_copy_string(message);
  result = caml_alloc_small(1, 0);
  Field(result, 0) = text;
  CAMLreturn(result);
}

/* Returns the [Handlers.process] of running the [Handlers.command]. The
   spans point into the OCaml heap, which nothing allocates in until
   [vx_process_run] returns. */
value voxi_process_run(value command) {
  CAMLparam1(command);
  CAMLlocal4(result, problem, out, err);
  vx_command c;
  c.program = vx_span_of(Field(command, 0));
  value arguments = Field(command, 1);
  c.argument_count = Wosize_val(arguments);
  vx_span *spans = vx_process_alloc(c.argument_count * sizeof *spans);
  for (size_t i = 0; i < c.argument_count; i++)
    spans[i] = vx_span_of(Field(arguments, i));
  c.arguments = spans;
  vx_span directory;
  c.directory = NULL;
  if (Is_some(Field(command, 2))) {
    directory = vx_span_of(Some_val(Field(command, 2)));
    c.directory = &directory;
  }
  c.inherit = Bool_val(Field(command, 3));
  value variables = Field(command, 4);
  c.variable_count = Wosize_val(variables);
  vx_span *names = vx_process_alloc(c.variable_count * sizeof *names);
  vx_span *values = vx_process_alloc(c.variable_count * sizeof *values);
  for (size_t i = 0; i < c.variable_count; i++) {
    names[i] = vx_span_of(Field(Field(variables, i), 0));
    values[i] = vx_span_of(Field(Field(variables, i), 1));
  }
  c.names = names;
  c.values = values;
  c.input = vx_span_of(Field(command, 5));
  c.limit = Long_val(Field(command, 6));
  c.deadline = Long_val(Field(command, 7));
  vx_finished f;
  vx_process_run(&c, &f);
  free(spans);
  free(names);
  free(values);
  if (f.outcome != VX_PROCESS_RAN) {
    problem = vx_problem(&f);
    result = caml_alloc_small(1, f.outcome == VX_PROCESS_NOT_STARTED ? 1 : 2);
    Field(result, 0) = problem;
    CAMLreturn(result);
  }
  out = caml_alloc_initialized_string(f.out.length, f.out.bytes);
  err = caml_alloc_initialized_string(f.err.length, f.err.bytes);
  free(f.out.bytes);
  free(f.err.bytes);
  result = caml_alloc_small(6, 0);
  Field(result, 0) = Val_bool(f.signaled);
  Field(result, 1) = Val_int(f.status);
  Field(result, 2) = out;
  Field(result, 3) = err;
  Field(result, 4) = Val_bool(f.truncated);
  Field(result, 5) = Val_bool(f.timed_out);
  CAMLreturn(result);
}
