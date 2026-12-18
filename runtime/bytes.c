/* Bytes share the layout of a text, under their own tag, and need not be
   valid UTF-8. Length, get, compare and ++ are the text routines. Every
   routine here borrows its arguments. */
static V vx_bytes_new(int64_t len) {
  V b = vx_text_new(len);
  ((vx_header *)b)->tag = VX_BYTES;
  return b;
}

static V vx_bytes_of(const char *bytes, size_t len) {
  V b = vx_bytes_new((int64_t)len);
  memcpy((char *)vx_txt(b)->bytes, bytes, len);
  return b;
}

VX_DEF V vx_bytes_slice(V start, V stop, V bytes) {
  int64_t from = vx_int(start), to = vx_int(stop), len = vx_txt(bytes)->len;
  if (from < 0 || to < from || to > len) return VX_ENUM(VX_TAG_NOTHING);
  return vx_just(vx_bytes_of(vx_txt(bytes)->bytes + from, (size_t)(to - from)));
}

VX_DEF V vx_bytes_from_list(V values) {
  int64_t len = 0;
  for (V c = values; c != VX_NIL; c = VX_F(c, 1), len++) {
    int64_t n = vx_int(VX_F(c, 0));
    if (n < 0 || n > 255) return VX_ENUM(VX_TAG_NOTHING);
  }
  V b = vx_bytes_new(len);
  char *p = (char *)vx_txt(b)->bytes;
  for (V c = values; c != VX_NIL; c = VX_F(c, 1))
    *p++ = (char)vx_int(VX_F(c, 0));
  return vx_just(b);
}

VX_DEF V vx_bytes_to_list(V bytes) {
  const unsigned char *s = (const unsigned char *)vx_txt(bytes)->bytes;
  V list = VX_NIL;
  for (int64_t i = vx_txt(bytes)->len; i > 0; i--)
    list = vx_cons(0, vx_mkint(s[i - 1]), list);
  return list;
}

VX_DEF V vx_bytes_concat(V parts) {
  int64_t len = 0;
  for (V c = parts; c != VX_NIL; c = VX_F(c, 1)) len += vx_txt(VX_F(c, 0))->len;
  V b = vx_bytes_new(len);
  char *p = (char *)vx_txt(b)->bytes;
  for (V c = parts; c != VX_NIL; c = VX_F(c, 1)) {
    memcpy(p, vx_txt(VX_F(c, 0))->bytes, (size_t)vx_txt(VX_F(c, 0))->len);
    p += vx_txt(VX_F(c, 0))->len;
  }
  return b;
}

VX_DEF V vx_bytes_from_text(V text) {
  return vx_bytes_of(vx_txt(text)->bytes, (size_t)vx_txt(text)->len);
}

VX_DEF V vx_bytes_to_text(V bytes) {
  const char *s = vx_txt(bytes)->bytes;
  size_t len = (size_t)vx_txt(bytes)->len;
  size_t bad = vx_utf8_error((const unsigned char *)s, len);
  if (bad < len) return vx_unary(VX_TAG_ERR, vx_mkint((int64_t)bad));
  return vx_unary(VX_TAG_OK, vx_text_of(s, len));
}

VX_DEF V vx_show_bytes(V bytes) {
  static const char digits[] = "0123456789abcdef";
  const unsigned char *s = (const unsigned char *)vx_txt(bytes)->bytes;
  int64_t len = vx_txt(bytes)->len;
  V t = vx_text_new(2 * len);
  char *p = (char *)vx_txt(t)->bytes;
  for (int64_t i = 0; i < len; i++) {
    *p++ = digits[s[i] >> 4];
    *p++ = digits[s[i] & 15];
  }
  return t;
}
