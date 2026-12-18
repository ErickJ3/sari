#define CAML_NAME_SPACE
#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <stdio.h>
#include <stdlib.h>

/* The child is still running when memory runs out, so the interpreter
   cannot raise Out_of_memory here. */
static void sr_abort(const char *message) {
  fputs(message, stderr);
  exit(2);
}

#include "process.c"

static sr_span sr_span_of(value text) {
  return (sr_span){String_val(text), caml_string_length(text)};
}

static value sr_problem(const sr_finished *f) {
  CAMLparam0();
  CAMLlocal2(result, text);
  const char *message = NULL;
  int problem = sr_process_problem(f, &message);
  if (problem != SR_PROBLEM_FAILED) CAMLreturn(Val_int(problem));
  text = caml_copy_string(message);
  result = caml_alloc_small(1, 0);
  Field(result, 0) = text;
  CAMLreturn(result);
}

/* Returns the [Handlers.process] of running the [Handlers.command]. The
   spans point into the OCaml heap, which nothing allocates in until
   [sr_process_run] returns. */
value sari_process_run(value command) {
  CAMLparam1(command);
  CAMLlocal5(result, problem, out, err, usage);
  sr_command c;
  c.program = sr_span_of(Field(command, 0));
  value arguments = Field(command, 1);
  c.argument_count = Wosize_val(arguments);
  sr_span *spans = sr_process_alloc(c.argument_count * sizeof *spans);
  for (size_t i = 0; i < c.argument_count; i++)
    spans[i] = sr_span_of(Field(arguments, i));
  c.arguments = spans;
  sr_span directory;
  c.directory = NULL;
  if (Is_some(Field(command, 2))) {
    directory = sr_span_of(Some_val(Field(command, 2)));
    c.directory = &directory;
  }
  c.inherit = Bool_val(Field(command, 3));
  value variables = Field(command, 4);
  c.variable_count = Wosize_val(variables);
  sr_span *names = sr_process_alloc(c.variable_count * sizeof *names);
  sr_span *values = sr_process_alloc(c.variable_count * sizeof *values);
  for (size_t i = 0; i < c.variable_count; i++) {
    names[i] = sr_span_of(Field(Field(variables, i), 0));
    values[i] = sr_span_of(Field(Field(variables, i), 1));
  }
  c.names = names;
  c.values = values;
  c.input = sr_span_of(Field(command, 5));
  c.limit = Long_val(Field(command, 6));
  c.deadline = Long_val(Field(command, 7));
  c.discard_stdout = Bool_val(Field(command, 8));
  c.discard_stderr = Bool_val(Field(command, 9));
  sr_finished f;
  sr_process_run(&c, &f);
  free(spans);
  free(names);
  free(values);
  if (f.outcome != SR_PROCESS_RAN) {
    problem = sr_problem(&f);
    result = caml_alloc_small(1, f.outcome == SR_PROCESS_NOT_STARTED ? 1 : 2);
    Field(result, 0) = problem;
    CAMLreturn(result);
  }
  out = caml_alloc_initialized_string(f.out.length, f.out.bytes);
  err = caml_alloc_initialized_string(f.err.length, f.err.bytes);
  free(f.out.bytes);
  free(f.err.bytes);
  usage = caml_alloc_small(8, 0);
  Field(usage, 0) = Val_long(f.wall);
  Field(usage, 1) = Val_long(f.user);
  Field(usage, 2) = Val_long(f.system);
  Field(usage, 3) = Val_long(f.peak_bytes);
  Field(usage, 4) = Val_long(f.minor_faults);
  Field(usage, 5) = Val_long(f.major_faults);
  Field(usage, 6) = Val_long(f.voluntary_switches);
  Field(usage, 7) = Val_long(f.involuntary_switches);
  result = caml_alloc_small(7, 0);
  Field(result, 0) = Val_bool(f.signaled);
  Field(result, 1) = Val_int(f.status);
  Field(result, 2) = out;
  Field(result, 3) = err;
  Field(result, 4) = Val_bool(f.truncated);
  Field(result, 5) = Val_bool(f.timed_out);
  Field(result, 6) = usage;
  CAMLreturn(result);
}
