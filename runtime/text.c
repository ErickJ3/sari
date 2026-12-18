/* Borrows its parts. Text interpolations call sr_concat and sr_show_int at
   every site; out of line they cost a call each but cut clang -O2 time. */
SR_DEF V sr_concat(int n, const V *parts) {
  int64_t len = 0;
  for (int i = 0; i < n; i++) len += sr_txt(parts[i])->len;
  V t = sr_text_new(len);
  char *p = (char *)sr_txt(t)->bytes;
  for (int i = 0; i < n; i++) {
    memcpy(p, sr_txt(parts[i])->bytes, (size_t)sr_txt(parts[i])->len);
    p += sr_txt(parts[i])->len;
  }
  return t;
}

/* Takes both, two texts or two Bytes. A unique heap cell on the left grows
   in place. */
SR_DEF V sr_text_append(V a, V b) {
  sr_text *x = sr_txt(a), *y = sr_txt(b);
  if (x->h.rc == 1 && x->bytes == (const char *)(x + 1)) {
    sr_text *grown = realloc(x, sizeof(sr_text) + (size_t)(x->len + y->len) + 1);
    if (!grown) sr_abort("sari: out of memory\n");
    SR_IN_DEBUG(sr_reused++);
    grown->bytes = (const char *)(grown + 1);
    memcpy((char *)grown->bytes + grown->len, y->bytes, (size_t)y->len);
    grown->len += y->len;
    ((char *)grown->bytes)[grown->len] = 0;
    sr_drop(b);
    return (V)grown;
  }
  V parts[2] = {a, b};
  V t = sr_concat(2, parts);
  ((sr_header *)t)->tag = x->h.tag;
  sr_drop(a);
  sr_drop(b);
  return t;
}

SR_DEF V sr_show_int(V v) {
  char buffer[24];
  int len = snprintf(buffer, sizeof buffer, "%lld", (long long)sr_int(v));
  return sr_text_of(buffer, (size_t)len);
}

/* The shortest %.{p-1}e that reads back, written in positional notation. */
SR_DEF V sr_show_float(V v) {
  double x = sr_double(v);
  if (isnan(x)) return sr_text_of("nan", 3);
  if (isinf(x)) return x > 0 ? sr_text_of("inf", 3) : sr_text_of("-inf", 4);
  char e[40];
  for (int p = 1; p <= 17; p++) {
    snprintf(e, sizeof e, "%.*e", p - 1, x);
    if (p == 17 || strtod(e, NULL) == x) break;
  }
  const char *s = e;
  int negative = *s == '-';
  if (negative) s++;
  char digits[24];
  int count = 0;
  for (; *s != 'e'; s++)
    if (*s != '.') digits[count++] = *s;
  int point = 1 + atoi(s + 1);
  char out[400];
  int n = 0;
  if (negative) out[n++] = '-';
  if (point <= 0) {
    out[n++] = '0';
    out[n++] = '.';
    for (int i = 0; i < -point; i++) out[n++] = '0';
    memcpy(out + n, digits, count);
    n += count;
  } else if (point >= count) {
    memcpy(out + n, digits, count);
    n += count;
    for (int i = 0; i < point - count; i++) out[n++] = '0';
    out[n++] = '.';
    out[n++] = '0';
  } else {
    memcpy(out + n, digits, point);
    n += point;
    out[n++] = '.';
    memcpy(out + n, digits + point, count - point);
    n += count - point;
  }
  return sr_text_of(out, (size_t)n);
}

/* The offset of the first sequence that is not valid UTF-8, or [len]. */
static size_t sr_utf8_error(const unsigned char *s, size_t len) {
  size_t i = 0;
  while (i < len) {
    unsigned char c = s[i];
    size_t need;
    unsigned char lo = 0x80, hi = 0xBF;
    if (c < 0x80) {
      i++;
      continue;
    } else if (c >= 0xC2 && c <= 0xDF)
      need = 1;
    else if (c >= 0xE0 && c <= 0xEF) {
      need = 2;
      if (c == 0xE0) lo = 0xA0;
      if (c == 0xED) hi = 0x9F;
    } else if (c >= 0xF0 && c <= 0xF4) {
      need = 3;
      if (c == 0xF0) lo = 0x90;
      if (c == 0xF4) hi = 0x8F;
    } else
      return i;
    if (i + need >= len) return i;
    if (s[i + 1] < lo || s[i + 1] > hi) return i;
    for (size_t k = 2; k <= need; k++)
      if (s[i + k] < 0x80 || s[i + k] > 0xBF) return i;
    i += need + 1;
  }
  return len;
}

SR_DEF int sr_valid_utf8(const unsigned char *s, size_t len) {
  return sr_utf8_error(s, len) == len;
}

SR_DEF V sr_text_byte_length(V text) { return sr_mkint(sr_txt(text)->len); }

SR_DEF V sr_text_byte_at(V offset, V text) {
  int64_t i = sr_int(offset);
  if (i < 0 || i >= sr_txt(text)->len) return SR_ENUM(SR_TAG_NOTHING);
  return sr_just(sr_mkint((unsigned char)sr_txt(text)->bytes[i]));
}

/* Invariant: every text is valid UTF-8. The lexer, the arguments of main,
   Files.read and Stdin.line reject malformed bytes, and no primitive builds them, so
   sr_text_length and sr_next_scalar decode without validating. */
static int sr_is_continuation(unsigned char byte) {
  return (byte & 0xC0) == 0x80;
}

SR_DEF V sr_text_length(V text) {
  const unsigned char *s = (const unsigned char *)sr_txt(text)->bytes;
  int64_t len = sr_txt(text)->len, count = 0;
  for (int64_t i = 0; i < len; i++) count += !sr_is_continuation(s[i]);
  return sr_mkint(count);
}

/* Decodes the scalar at s[*i] and moves *i past it. The bounds check is only
   a guard: a valid text never ends inside a sequence. */
static int32_t sr_next_scalar(const unsigned char *s, int64_t len, int64_t *i) {
  unsigned char lead = s[*i];
  int n = lead < 0x80 ? 1 : lead < 0xE0 ? 2 : lead < 0xF0 ? 3 : 4;
  int32_t code = n == 1 ? lead : lead & (0x7F >> n);
  for (int k = 1; k < n && *i + k < len; k++)
    code = code << 6 | (s[*i + k] & 0x3F);
  *i += n;
  return code;
}

SR_DEF V sr_text_fold(V f, V total, V text) {
  const unsigned char *s = (const unsigned char *)sr_txt(text)->bytes;
  int64_t len = sr_txt(text)->len;
  for (int64_t i = 0; i < len;) {
    int32_t code = sr_next_scalar(s, len, &i);
    sr_dup(f);
    total = sr_call2(f, total, sr_mkint(code));
  }
  sr_drop(f);
  sr_drop(text);
  return total;
}

SR_DEF V sr_text_from_scalar(V scalar) {
  int64_t c = sr_int(scalar);
  if (c < 0 || c > 0x10FFFF || (c >= 0xD800 && c <= 0xDFFF))
    return SR_ENUM(SR_TAG_NOTHING);
  char b[4];
  int n;
  if (c < 0x80) {
    b[0] = (char)c;
    n = 1;
  } else if (c < 0x800) {
    b[0] = (char)(0xC0 | c >> 6);
    b[1] = (char)(0x80 | (c & 0x3F));
    n = 2;
  } else if (c < 0x10000) {
    b[0] = (char)(0xE0 | c >> 12);
    b[1] = (char)(0x80 | (c >> 6 & 0x3F));
    b[2] = (char)(0x80 | (c & 0x3F));
    n = 3;
  } else {
    b[0] = (char)(0xF0 | c >> 18);
    b[1] = (char)(0x80 | (c >> 12 & 0x3F));
    b[2] = (char)(0x80 | (c >> 6 & 0x3F));
    b[3] = (char)(0x80 | (c & 0x3F));
    n = 4;
  }
  return sr_just(sr_text_of(b, (size_t)n));
}

SR_DEF V sr_text_slice(V start, V stop, V text) {
  int64_t from = sr_int(start), to = sr_int(stop);
  if (from < 0 || to < from) return SR_ENUM(SR_TAG_NOTHING);
  const unsigned char *s = (const unsigned char *)sr_txt(text)->bytes;
  int64_t len = sr_txt(text)->len, i = 0, first = 0;
  for (int64_t count = 0; count < to; count++) {
    if (count == from) first = i;
    if (i >= len) return SR_ENUM(SR_TAG_NOTHING);
    do i++;
    while (i < len && sr_is_continuation(s[i]));
  }
  if (from == to) first = i;
  return sr_just(sr_text_of((const char *)s + first, (size_t)(i - first)));
}

SR_DEF V sr_text_byte_slice(V start, V stop, V text) {
  int64_t from = sr_int(start), to = sr_int(stop), len = sr_txt(text)->len;
  const unsigned char *s = (const unsigned char *)sr_txt(text)->bytes;
  if (from < 0 || to < from || to > len) return SR_ENUM(SR_TAG_NOTHING);
  if ((from < len && sr_is_continuation(s[from])) ||
      (to < len && sr_is_continuation(s[to])))
    return SR_ENUM(SR_TAG_NOTHING);
  return sr_just(sr_text_of((const char *)s + from, (size_t)(to - from)));
}

/* Lines, split_once, trim and join borrow their arguments. They match
   bytes: in valid UTF-8 a match of a valid separator, or of LF, CR or an
   ASCII space, always falls between two scalars. */
SR_DEF V sr_text_lines(V text) {
  const char *s = sr_txt(text)->bytes;
  int64_t len = sr_txt(text)->len;
  V result = SR_NIL, *end = &result;
  for (int64_t start = 0; start < len;) {
    const char *feed = memchr(s + start, '\n', (size_t)(len - start));
    int64_t stop = feed ? feed - s : len, next = stop + 1;
    if (feed && stop > start && s[stop - 1] == '\r') stop--;
    V cell = sr_con(0, 0, 2);
    SR_F(cell, 0) = sr_text_of(s + start, (size_t)(stop - start));
    SR_F(cell, 1) = SR_NIL;
    *end = cell;
    end = &SR_F(cell, 1);
    start = next;
  }
  return result;
}

SR_DEF V sr_text_split_once(V separator, V text) {
  const char *p = sr_txt(separator)->bytes, *s = sr_txt(text)->bytes;
  int64_t n = sr_txt(separator)->len, len = sr_txt(text)->len;
  for (int64_t i = 0; i + n <= len; i++)
    if (memcmp(s + i, p, (size_t)n) == 0) {
      V pair = sr_con(0, 0, 2);
      SR_F(pair, 0) = sr_text_of(s, (size_t)i);
      SR_F(pair, 1) = sr_text_of(s + i + n, (size_t)(len - i - n));
      return sr_just(pair);
    }
  return SR_ENUM(SR_TAG_NOTHING);
}

static int sr_is_ascii_space(char c) {
  return c == ' ' || c == '\t' || c == '\n' || c == '\f' || c == '\r';
}

SR_DEF V sr_text_trim(V text) {
  const char *s = sr_txt(text)->bytes;
  int64_t len = sr_txt(text)->len, start = 0, stop = len;
  while (start < stop && sr_is_ascii_space(s[start])) start++;
  while (stop > start && sr_is_ascii_space(s[stop - 1])) stop--;
  if (start == 0 && stop == len) {
    sr_dup(text);
    return text;
  }
  return sr_text_of(s + start, (size_t)(stop - start));
}

SR_DEF V sr_text_join(V separator, V parts) {
  int64_t n = sr_txt(separator)->len, len = 0;
  for (V c = parts; c != SR_NIL; c = SR_F(c, 1))
    len += sr_txt(SR_F(c, 0))->len + (c == parts ? 0 : n);
  V t = sr_text_new(len);
  char *p = (char *)sr_txt(t)->bytes;
  for (V c = parts; c != SR_NIL; c = SR_F(c, 1)) {
    if (c != parts) {
      memcpy(p, sr_txt(separator)->bytes, (size_t)n);
      p += n;
    }
    memcpy(p, sr_txt(SR_F(c, 0))->bytes, (size_t)sr_txt(SR_F(c, 0))->len);
    p += sr_txt(SR_F(c, 0))->len;
  }
  return t;
}
