/* The real Net and Fetch handlers, pasted after http.c only into programs
   whose main receives one of them, so that the others neither include nor
   link libcurl. */

static V vx_net_refused(const char *reason) {
  return vx_unary(VX_TAG_ERR, vx_unary(VX_TAG_REFUSED,
                                       vx_text_of(reason, strlen(reason))));
}

/* Frees the body of the result. */
static V vx_net_response(vx_http_result *result) {
  switch (result->outcome) {
  case VX_HTTP_TIMEOUT:
    return vx_unary(VX_TAG_ERR, VX_ENUM(VX_TAG_TIMEOUT));
  case VX_HTTP_REFUSED:
    return vx_net_refused(result->reason);
  case VX_HTTP_NO_MEMORY:
    vx_abort("voxi: out of memory\n");
  }
  V response;
  if (vx_valid_utf8((const unsigned char *)result->body, result->length)) {
    response = vx_con(0, VX_TAG_RESPONSE, 2);
    VX_F(response, 0) = vx_mkint(result->code);
    VX_F(response, 1) = vx_text_of(result->body, result->length);
    response = vx_unary(VX_TAG_OK, response);
  } else
    response = vx_net_refused("body is not valid UTF-8");
  free(result->body);
  return response;
}

VX_DEF V vx_net_get(V url) {
  vx_http_result result;
  vx_http_get(vx_txt(url)->bytes, (size_t)vx_txt(url)->len, vx_http_timeout(),
              &result);
  return vx_net_response(&result);
}

VX_DEF V vx_fetch_get_all(V limit, V deadline, V requests) {
  int64_t most = vx_int(limit);
  if (most < 1)
    return vx_unary(VX_TAG_ERR, vx_unary(VX_TAG_BAD_LIMIT, vx_mkint(most)));
  int64_t millis = -1;
  if (deadline != VX_ENUM(VX_TAG_NOTHING)) {
    millis = vx_int(VX_F(VX_F(deadline, 0), 0));
    if (millis < 0) millis = 0;
  }
  size_t count = 0;
  for (V l = requests; l != VX_NIL; l = VX_F(l, 1)) count++;
  vx_http_request *each = malloc((count ? count : 1) * sizeof *each);
  vx_http_result *results = malloc((count ? count : 1) * sizeof *results);
  if (!each || !results) vx_abort("voxi: out of memory\n");
  count = 0;
  for (V l = requests; l != VX_NIL; l = VX_F(l, 1), count++) {
    V url = VX_F(VX_F(l, 0), 0);
    each[count].url = vx_txt(url)->bytes;
    each[count].length = (size_t)vx_txt(url)->len;
  }
  vx_http_get_all(each, count, most, millis, results);
  V list = VX_NIL, *end = &list;
  for (size_t i = 0; i < count; i++) {
    V cell = vx_cons(0, vx_net_response(&results[i]), VX_NIL);
    *end = cell;
    end = &VX_F(cell, 1);
  }
  free(each);
  free(results);
  return vx_unary(VX_TAG_OK, list);
}
