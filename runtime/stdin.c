static V sr_stdin_failed(const char *reason) {
  return sr_unary(SR_TAG_ERR, sr_unary(SR_TAG_STDIN_FAILED,
                                       sr_text_of(reason, strlen(reason))));
}

/* A line without its LF, and without a CR right before that LF, as
   sr_text_lines splits. */
SR_DEF V sr_stdin_line(V unit) {
  (void)unit;
  static char *line;
  static size_t cap;
  ssize_t len = getline(&line, &cap, stdin);
  if (len < 0) {
    if (feof(stdin)) return sr_unary(SR_TAG_OK, SR_ENUM(SR_TAG_NOTHING));
    if (errno == ENOMEM) sr_abort("sari: out of memory\n");
    V failed = sr_stdin_failed(strerror(errno));
    clearerr(stdin);
    return failed;
  }
  if (len > 0 && line[len - 1] == '\n' && --len > 0 && line[len - 1] == '\r')
    len--;
  if (!sr_valid_utf8((const unsigned char *)line, (size_t)len))
    return sr_stdin_failed("not valid UTF-8");
  return sr_unary(SR_TAG_OK, sr_just(sr_text_of(line, (size_t)len)));
}
