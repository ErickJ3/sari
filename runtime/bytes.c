/* Bytes share the layout of a text, under their own tag, and need not be
   valid UTF-8. Length, get, compare and ++ are the text routines. Every
   routine here borrows its arguments. */
static V sr_bytes_new(int64_t len) {
  V b = sr_text_new(len);
  ((sr_header *)b)->tag = SR_BYTES;
  return b;
}

static V sr_bytes_of(const char *bytes, size_t len) {
  V b = sr_bytes_new((int64_t)len);
  memcpy((char *)sr_txt(b)->bytes, bytes, len);
  return b;
}

SR_DEF V sr_bytes_slice(V start, V stop, V bytes) {
  int64_t from = sr_int(start), to = sr_int(stop), len = sr_txt(bytes)->len;
  if (from < 0 || to < from || to > len) return SR_ENUM(SR_TAG_NOTHING);
  return sr_just(sr_bytes_of(sr_txt(bytes)->bytes + from, (size_t)(to - from)));
}

SR_DEF V sr_bytes_from_list(V values) {
  int64_t len = 0;
  for (V c = values; c != SR_NIL; c = SR_F(c, 1), len++) {
    int64_t n = sr_int(SR_F(c, 0));
    if (n < 0 || n > 255) return SR_ENUM(SR_TAG_NOTHING);
  }
  V b = sr_bytes_new(len);
  char *p = (char *)sr_txt(b)->bytes;
  for (V c = values; c != SR_NIL; c = SR_F(c, 1))
    *p++ = (char)sr_int(SR_F(c, 0));
  return sr_just(b);
}

SR_DEF V sr_bytes_to_list(V bytes) {
  const unsigned char *s = (const unsigned char *)sr_txt(bytes)->bytes;
  V list = SR_NIL;
  for (int64_t i = sr_txt(bytes)->len; i > 0; i--)
    list = sr_cons(0, sr_mkint(s[i - 1]), list);
  return list;
}

SR_DEF V sr_bytes_concat(V parts) {
  int64_t len = 0;
  for (V c = parts; c != SR_NIL; c = SR_F(c, 1)) len += sr_txt(SR_F(c, 0))->len;
  V b = sr_bytes_new(len);
  char *p = (char *)sr_txt(b)->bytes;
  for (V c = parts; c != SR_NIL; c = SR_F(c, 1)) {
    memcpy(p, sr_txt(SR_F(c, 0))->bytes, (size_t)sr_txt(SR_F(c, 0))->len);
    p += sr_txt(SR_F(c, 0))->len;
  }
  return b;
}

SR_DEF V sr_bytes_from_text(V text) {
  return sr_bytes_of(sr_txt(text)->bytes, (size_t)sr_txt(text)->len);
}

SR_DEF V sr_bytes_to_text(V bytes) {
  const char *s = sr_txt(bytes)->bytes;
  size_t len = (size_t)sr_txt(bytes)->len;
  size_t bad = sr_utf8_error((const unsigned char *)s, len);
  if (bad < len) return sr_unary(SR_TAG_ERR, sr_mkint((int64_t)bad));
  return sr_unary(SR_TAG_OK, sr_text_of(s, len));
}

SR_DEF V sr_show_bytes(V bytes) {
  static const char digits[] = "0123456789abcdef";
  const unsigned char *s = (const unsigned char *)sr_txt(bytes)->bytes;
  int64_t len = sr_txt(bytes)->len;
  V t = sr_text_new(2 * len);
  char *p = (char *)sr_txt(t)->bytes;
  for (int64_t i = 0; i < len; i++) {
    *p++ = digits[s[i] >> 4];
    *p++ = digits[s[i] & 15];
  }
  return t;
}
