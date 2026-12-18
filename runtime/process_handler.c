static V sr_process_failure(const sr_finished *f) {
  const char *message = NULL;
  int problem = sr_process_problem(f, &message);
  if (f->outcome == SR_PROCESS_NO_DIRECTORY)
    return sr_unary(SR_TAG_ERR,
                    sr_unary(SR_TAG_PROCESS_DIRECTORY,
                             problem == SR_PROBLEM_FAILED
                                 ? sr_unary(SR_TAG_FAILED,
                                            sr_text_of(message,
                                                       strlen(message)))
                                 : SR_ENUM(problem == SR_PROBLEM_MISSING
                                               ? SR_TAG_MISSING
                                               : SR_TAG_DENIED)));
  if (problem == SR_PROBLEM_FAILED)
    return sr_unary(SR_TAG_ERR,
                    sr_unary(SR_TAG_PROCESS_FAILED,
                             sr_text_of(message, strlen(message))));
  return sr_unary(SR_TAG_ERR, SR_ENUM(problem == SR_PROBLEM_MISSING
                                          ? SR_TAG_PROCESS_MISSING
                                          : SR_TAG_PROCESS_DENIED));
}

static sr_span sr_span_of(V text) {
  return (sr_span){sr_txt(text)->bytes, (size_t)sr_txt(text)->len};
}

/* The fields of Process.Command, in their declared order. */
SR_DEF V sr_process_run_command(V command) {
  sr_command c;
  c.program = sr_span_of(SR_F(command, 0));
  size_t count = 0;
  for (V l = SR_F(command, 1); l != SR_NIL; l = SR_F(l, 1)) count++;
  sr_span *arguments = sr_process_alloc(count * sizeof *arguments);
  count = 0;
  for (V l = SR_F(command, 1); l != SR_NIL; l = SR_F(l, 1))
    arguments[count++] = sr_span_of(SR_F(l, 0));
  c.arguments = arguments;
  c.argument_count = count;
  sr_span directory;
  c.directory = NULL;
  if (SR_F(command, 2) != SR_ENUM(SR_TAG_NOTHING)) {
    directory = sr_span_of(SR_F(SR_F(command, 2), 0));
    c.directory = &directory;
  }
  V environment = SR_F(command, 3);
  c.inherit = sr_tag(environment) == SR_TAG_INHERIT;
  count = 0;
  for (V l = SR_F(environment, 0); l != SR_NIL; l = SR_F(l, 1)) count++;
  sr_span *names = sr_process_alloc(count * sizeof *names);
  sr_span *values = sr_process_alloc(count * sizeof *values);
  count = 0;
  for (V l = SR_F(environment, 0); l != SR_NIL; l = SR_F(l, 1), count++) {
    names[count] = sr_span_of(SR_F(SR_F(l, 0), 0));
    values[count] = sr_span_of(SR_F(SR_F(l, 0), 1));
  }
  c.names = names;
  c.values = values;
  c.variable_count = count;
  c.input = sr_span_of(SR_F(command, 4));
  c.limit = sr_int(SR_F(command, 5));
  c.deadline = -1;
  if (SR_F(command, 6) != SR_ENUM(SR_TAG_NOTHING)) {
    int64_t millis = sr_int(SR_F(SR_F(SR_F(command, 6), 0), 0));
    c.deadline = millis < 0 ? 0 : millis;
  }
  c.discard_stdout = SR_F(command, 7) == SR_ENUM(SR_TAG_DISCARD);
  c.discard_stderr = SR_F(command, 8) == SR_ENUM(SR_TAG_DISCARD);
  sr_finished f;
  sr_process_run(&c, &f);
  free(arguments);
  free(names);
  free(values);
  if (f.outcome != SR_PROCESS_RAN) return sr_process_failure(&f);
  V finished = sr_con(0, SR_TAG_FINISHED, 6);
  SR_F(finished, 0) = sr_unary(f.signaled ? SR_TAG_SIGNALED : SR_TAG_EXITED,
                               sr_mkint(f.status));
  SR_F(finished, 1) = sr_bytes_of(f.out.bytes, f.out.length);
  SR_F(finished, 2) = sr_bytes_of(f.err.bytes, f.err.length);
  SR_F(finished, 3) = SR_BOOL(f.truncated);
  SR_F(finished, 4) = SR_BOOL(f.timed_out);
  V usage = sr_con(0, SR_TAG_USAGE, 8);
  SR_F(usage, 0) = sr_unary(SR_TAG_DURATION, sr_mkint(f.wall));
  SR_F(usage, 1) = sr_unary(SR_TAG_DURATION, sr_mkint(f.user));
  SR_F(usage, 2) = sr_unary(SR_TAG_DURATION, sr_mkint(f.system));
  SR_F(usage, 3) = sr_mkint(f.peak_bytes);
  SR_F(usage, 4) = sr_mkint(f.minor_faults);
  SR_F(usage, 5) = sr_mkint(f.major_faults);
  SR_F(usage, 6) = sr_mkint(f.voluntary_switches);
  SR_F(usage, 7) = sr_mkint(f.involuntary_switches);
  SR_F(finished, 5) = usage;
  free(f.out.bytes);
  free(f.err.bytes);
  return sr_unary(SR_TAG_OK, finished);
}
