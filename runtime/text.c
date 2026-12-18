static V vx_text_new(int64_t len) {
  vx_text *t = vx_alloc(sizeof(vx_text) + (size_t)len + 1, VX_TEXT, 0);
  t->len = len;
  t->bytes = (const char *)(t + 1);
  ((char *)(t + 1))[len] = 0;
  return (V)t;
}

static inline vx_text *vx_txt(V v) { return (vx_text *)v; }

static V vx_text_of(const char *bytes, size_t len) {
  V t = vx_text_new((int64_t)len);
  memcpy((char *)vx_txt(t)->bytes, bytes, len);
  return t;
}

static int vx_text_order(V a, V b) {
  vx_text *x = vx_txt(a), *y = vx_txt(b);
  int64_t n = x->len < y->len ? x->len : y->len;
  int c = memcmp(x->bytes, y->bytes, (size_t)n);
  if (c != 0) return c < 0 ? -1 : 1;
  return (x->len > y->len) - (x->len < y->len);
}

static int vx_text_is(V v, const char *bytes, int64_t len) {
  return vx_txt(v)->len == len && memcmp(vx_txt(v)->bytes, bytes, len) == 0;
}

/* Borrows its parts. Text interpolations call vx_concat and vx_show_int at
   every site; out of line they cost a call each but cut clang -O2 time. */
__attribute__((noinline)) static V vx_concat(int n, const V *parts) {
  int64_t len = 0;
  for (int i = 0; i < n; i++) len += vx_txt(parts[i])->len;
  V t = vx_text_new(len);
  char *p = (char *)vx_txt(t)->bytes;
  for (int i = 0; i < n; i++) {
    memcpy(p, vx_txt(parts[i])->bytes, (size_t)vx_txt(parts[i])->len);
    p += vx_txt(parts[i])->len;
  }
  return t;
}

/* Takes both, two texts or two Bytes. A unique heap cell on the left grows
   in place. */
static V vx_text_append(V a, V b) {
  vx_text *x = vx_txt(a), *y = vx_txt(b);
  if (x->h.rc == 1 && x->bytes == (const char *)(x + 1)) {
    vx_text *grown = realloc(x, sizeof(vx_text) + (size_t)(x->len + y->len) + 1);
    if (!grown) vx_abort("voxi: out of memory\n");
    VX_IN_DEBUG(vx_reused++);
    grown->bytes = (const char *)(grown + 1);
    memcpy((char *)grown->bytes + grown->len, y->bytes, (size_t)y->len);
    grown->len += y->len;
    ((char *)grown->bytes)[grown->len] = 0;
    vx_drop(b);
    return (V)grown;
  }
  V parts[2] = {a, b};
  V t = vx_concat(2, parts);
  ((vx_header *)t)->tag = x->h.tag;
  vx_drop(a);
  vx_drop(b);
  return t;
}

__attribute__((noinline)) static V vx_show_int(V v) {
  char buffer[24];
  int len = snprintf(buffer, sizeof buffer, "%lld", (long long)vx_int(v));
  return vx_text_of(buffer, (size_t)len);
}

/* The shortest %.{p-1}e that reads back, written in positional notation. */
static V vx_show_float(V v) {
  double x = vx_double(v);
  if (isnan(x)) return vx_text_of("nan", 3);
  if (isinf(x)) return x > 0 ? vx_text_of("inf", 3) : vx_text_of("-inf", 4);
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
  return vx_text_of(out, (size_t)n);
}

/* The offset of the first sequence that is not valid UTF-8, or [len]. */
static size_t vx_utf8_error(const unsigned char *s, size_t len) {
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

static int vx_valid_utf8(const unsigned char *s, size_t len) {
  return vx_utf8_error(s, len) == len;
}

static V vx_text_byte_length(V text) { return vx_mkint(vx_txt(text)->len); }

static V vx_text_byte_at(V offset, V text) {
  int64_t i = vx_int(offset);
  if (i < 0 || i >= vx_txt(text)->len) return VX_ENUM(VX_TAG_NOTHING);
  return vx_just(vx_mkint((unsigned char)vx_txt(text)->bytes[i]));
}

/* Invariant: every text is valid UTF-8. The lexer, the arguments of main,
   Files.read and Stdin.line reject malformed bytes, and no primitive builds them, so
   vx_text_length and vx_next_scalar decode without validating. */
static int vx_is_continuation(unsigned char byte) {
  return (byte & 0xC0) == 0x80;
}

static V vx_text_length(V text) {
  const unsigned char *s = (const unsigned char *)vx_txt(text)->bytes;
  int64_t len = vx_txt(text)->len, count = 0;
  for (int64_t i = 0; i < len; i++) count += !vx_is_continuation(s[i]);
  return vx_mkint(count);
}

/* Decodes the scalar at s[*i] and moves *i past it. The bounds check is only
   a guard: a valid text never ends inside a sequence. */
static int32_t vx_next_scalar(const unsigned char *s, int64_t len, int64_t *i) {
  unsigned char lead = s[*i];
  int n = lead < 0x80 ? 1 : lead < 0xE0 ? 2 : lead < 0xF0 ? 3 : 4;
  int32_t code = n == 1 ? lead : lead & (0x7F >> n);
  for (int k = 1; k < n && *i + k < len; k++)
    code = code << 6 | (s[*i + k] & 0x3F);
  *i += n;
  return code;
}

static V vx_text_fold(V f, V total, V text) {
  const unsigned char *s = (const unsigned char *)vx_txt(text)->bytes;
  int64_t len = vx_txt(text)->len;
  for (int64_t i = 0; i < len;) {
    int32_t code = vx_next_scalar(s, len, &i);
    vx_dup(f);
    total = vx_call2(f, total, vx_mkint(code));
  }
  vx_drop(f);
  vx_drop(text);
  return total;
}

static V vx_text_from_scalar(V scalar) {
  int64_t c = vx_int(scalar);
  if (c < 0 || c > 0x10FFFF || (c >= 0xD800 && c <= 0xDFFF))
    return VX_ENUM(VX_TAG_NOTHING);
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
  return vx_just(vx_text_of(b, (size_t)n));
}

static V vx_text_slice(V start, V stop, V text) {
  int64_t from = vx_int(start), to = vx_int(stop);
  if (from < 0 || to < from) return VX_ENUM(VX_TAG_NOTHING);
  const unsigned char *s = (const unsigned char *)vx_txt(text)->bytes;
  int64_t len = vx_txt(text)->len, i = 0, first = 0;
  for (int64_t count = 0; count < to; count++) {
    if (count == from) first = i;
    if (i >= len) return VX_ENUM(VX_TAG_NOTHING);
    do i++;
    while (i < len && vx_is_continuation(s[i]));
  }
  if (from == to) first = i;
  return vx_just(vx_text_of((const char *)s + first, (size_t)(i - first)));
}

static V vx_text_byte_slice(V start, V stop, V text) {
  int64_t from = vx_int(start), to = vx_int(stop), len = vx_txt(text)->len;
  const unsigned char *s = (const unsigned char *)vx_txt(text)->bytes;
  if (from < 0 || to < from || to > len) return VX_ENUM(VX_TAG_NOTHING);
  if ((from < len && vx_is_continuation(s[from])) ||
      (to < len && vx_is_continuation(s[to])))
    return VX_ENUM(VX_TAG_NOTHING);
  return vx_just(vx_text_of((const char *)s + from, (size_t)(to - from)));
}

/* Lines, split_once, trim and join borrow their arguments. They match
   bytes: in valid UTF-8 a match of a valid separator, or of LF, CR or an
   ASCII space, always falls between two scalars. */
static V vx_text_lines(V text) {
  const char *s = vx_txt(text)->bytes;
  int64_t len = vx_txt(text)->len;
  V result = VX_NIL, *end = &result;
  for (int64_t start = 0; start < len;) {
    const char *feed = memchr(s + start, '\n', (size_t)(len - start));
    int64_t stop = feed ? feed - s : len, next = stop + 1;
    if (feed && stop > start && s[stop - 1] == '\r') stop--;
    V cell = vx_con(0, 0, 2);
    VX_F(cell, 0) = vx_text_of(s + start, (size_t)(stop - start));
    VX_F(cell, 1) = VX_NIL;
    *end = cell;
    end = &VX_F(cell, 1);
    start = next;
  }
  return result;
}

static V vx_text_split_once(V separator, V text) {
  const char *p = vx_txt(separator)->bytes, *s = vx_txt(text)->bytes;
  int64_t n = vx_txt(separator)->len, len = vx_txt(text)->len;
  for (int64_t i = 0; i + n <= len; i++)
    if (memcmp(s + i, p, (size_t)n) == 0) {
      V pair = vx_con(0, 0, 2);
      VX_F(pair, 0) = vx_text_of(s, (size_t)i);
      VX_F(pair, 1) = vx_text_of(s + i + n, (size_t)(len - i - n));
      return vx_just(pair);
    }
  return VX_ENUM(VX_TAG_NOTHING);
}

static int vx_is_ascii_space(char c) {
  return c == ' ' || c == '\t' || c == '\n' || c == '\f' || c == '\r';
}

static V vx_text_trim(V text) {
  const char *s = vx_txt(text)->bytes;
  int64_t len = vx_txt(text)->len, start = 0, stop = len;
  while (start < stop && vx_is_ascii_space(s[start])) start++;
  while (stop > start && vx_is_ascii_space(s[stop - 1])) stop--;
  if (start == 0 && stop == len) {
    vx_dup(text);
    return text;
  }
  return vx_text_of(s + start, (size_t)(stop - start));
}

static V vx_text_join(V separator, V parts) {
  int64_t n = vx_txt(separator)->len, len = 0;
  for (V c = parts; c != VX_NIL; c = VX_F(c, 1))
    len += vx_txt(VX_F(c, 0))->len + (c == parts ? 0 : n);
  V t = vx_text_new(len);
  char *p = (char *)vx_txt(t)->bytes;
  for (V c = parts; c != VX_NIL; c = VX_F(c, 1)) {
    if (c != parts) {
      memcpy(p, vx_txt(separator)->bytes, (size_t)n);
      p += n;
    }
    memcpy(p, vx_txt(VX_F(c, 0))->bytes, (size_t)vx_txt(VX_F(c, 0))->len);
    p += vx_txt(VX_F(c, 0))->len;
  }
  return t;
}
