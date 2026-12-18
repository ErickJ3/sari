/* The real Net and Fetch handlers, pasted after http.c only into programs
   whose main receives one of them, so that the others neither include nor
   link libcurl. */

static V sr_net_refused(const char *reason) {
  return sr_unary(SR_TAG_ERR, sr_unary(SR_TAG_REFUSED,
                                       sr_text_of(reason, strlen(reason))));
}

/* Frees the body of the result. */
static V sr_net_response(sr_http_result *result) {
  switch (result->outcome) {
  case SR_HTTP_TIMEOUT:
    return sr_unary(SR_TAG_ERR, SR_ENUM(SR_TAG_TIMEOUT));
  case SR_HTTP_REFUSED:
    return sr_net_refused(result->reason);
  case SR_HTTP_NO_MEMORY:
    sr_abort("sari: out of memory\n");
  }
  V response;
  if (sr_valid_utf8((const unsigned char *)result->body, result->length)) {
    response = sr_con(0, SR_TAG_RESPONSE, 2);
    SR_F(response, 0) = sr_mkint(result->code);
    SR_F(response, 1) = sr_text_of(result->body, result->length);
    response = sr_unary(SR_TAG_OK, response);
  } else
    response = sr_net_refused("body is not valid UTF-8");
  free(result->body);
  return response;
}

SR_DEF V sr_net_get(V url) {
  sr_http_result result;
  sr_http_get(sr_txt(url)->bytes, (size_t)sr_txt(url)->len, sr_http_timeout(),
              &result);
  return sr_net_response(&result);
}

SR_DEF V sr_fetch_get_all(V limit, V deadline, V requests) {
  int64_t most = sr_int(limit);
  if (most < 1)
    return sr_unary(SR_TAG_ERR, sr_unary(SR_TAG_BAD_LIMIT, sr_mkint(most)));
  int64_t millis = -1;
  if (deadline != SR_ENUM(SR_TAG_NOTHING)) {
    millis = sr_int(SR_F(SR_F(deadline, 0), 0));
    if (millis < 0) millis = 0;
  }
  size_t count = 0;
  for (V l = requests; l != SR_NIL; l = SR_F(l, 1)) count++;
  sr_http_request *each = malloc((count ? count : 1) * sizeof *each);
  sr_http_result *results = malloc((count ? count : 1) * sizeof *results);
  if (!each || !results) sr_abort("sari: out of memory\n");
  count = 0;
  for (V l = requests; l != SR_NIL; l = SR_F(l, 1), count++) {
    V url = SR_F(SR_F(l, 0), 0);
    each[count].url = sr_txt(url)->bytes;
    each[count].length = (size_t)sr_txt(url)->len;
  }
  sr_http_get_all(each, count, most, millis, results);
  V list = SR_NIL, *end = &list;
  for (size_t i = 0; i < count; i++) {
    V cell = sr_cons(0, sr_net_response(&results[i]), SR_NIL);
    *end = cell;
    end = &SR_F(cell, 1);
  }
  free(each);
  free(results);
  return sr_unary(SR_TAG_OK, list);
}
