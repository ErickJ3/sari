/* The real Net handler, pasted after http.c only into programs whose main
   receives it, so that the others neither include nor link libcurl. */

static V vx_net_refused(const char *reason) {
  return vx_unary(VX_TAG_ERR, vx_unary(VX_TAG_REFUSED,
                                       vx_text_of(reason, strlen(reason))));
}

static V vx_net_get(V url) {
  vx_http_result result;
  vx_http_get(vx_txt(url)->bytes, (size_t)vx_txt(url)->len, &result);
  switch (result.outcome) {
  case VX_HTTP_TIMEOUT:
    return vx_unary(VX_TAG_ERR, VX_ENUM(VX_TAG_TIMEOUT));
  case VX_HTTP_REFUSED:
    return vx_net_refused(result.reason);
  case VX_HTTP_NO_MEMORY:
    vx_abort("voxi: out of memory\n");
  }
  V response;
  if (vx_valid_utf8((const unsigned char *)result.body, result.length)) {
    response = vx_con(0, VX_TAG_RESPONSE, 2);
    VX_F(response, 0) = vx_mkint(result.code);
    VX_F(response, 1) = vx_text_of(result.body, result.length);
    response = vx_unary(VX_TAG_OK, response);
  } else
    response = vx_net_refused("body is not valid UTF-8");
  free(result.body);
  return response;
}
