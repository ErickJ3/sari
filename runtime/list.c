static V vx_unary(int tag, V v) {
  V c = vx_con(0, tag, 1);
  VX_F(c, 0) = v;
  return c;
}

static V vx_cons(V token, V head, V tail) {
  V c = vx_con(token, 0, 2);
  VX_F(c, 0) = head;
  VX_F(c, 1) = tail;
  return c;
}

/* The head and tail of a cell the caller owns, which it gives up; a unique
   cell comes back as a token for the next cell. */
static V vx_uncons(V cell, V *head, V *tail) {
  *head = VX_F(cell, 0);
  *tail = VX_F(cell, 1);
  if (vx_unique(cell)) return cell;
  vx_dup(*head);
  vx_dup(*tail);
  vx_drop(cell);
  return 0;
}

static V vx_list_map(V f, V items) {
  V result = VX_NIL, *end = &result;
  while (items != VX_NIL) {
    V x, rest;
    V token = vx_uncons(items, &x, &rest);
    vx_dup(f);
    V y = vx_call1(f, x);
    V cell = vx_cons(token, y, VX_NIL);
    *end = cell;
    end = &VX_F(cell, 1);
    items = rest;
  }
  vx_drop(f);
  return result;
}

static V vx_list_each(V f, V items) {
  while (items != VX_NIL) {
    V x, rest;
    vx_free_token(vx_uncons(items, &x, &rest));
    vx_dup(f);
    vx_drop(vx_call1(f, x));
    items = rest;
  }
  vx_drop(f);
  return VX_UNIT;
}

static V vx_list_fold(V f, V total, V items) {
  while (items != VX_NIL) {
    V x, rest;
    vx_free_token(vx_uncons(items, &x, &rest));
    vx_dup(f);
    total = vx_call2(f, total, x);
    items = rest;
  }
  vx_drop(f);
  return total;
}

static V vx_list_find(V f, V items) {
  while (items != VX_NIL) {
    V x, rest;
    vx_free_token(vx_uncons(items, &x, &rest));
    vx_dup(f);
    vx_dup(x);
    if (vx_call1(f, x) == VX_TRUE) {
      vx_drop(f);
      vx_drop(rest);
      return vx_just(x);
    }
    vx_drop(x);
    items = rest;
  }
  vx_drop(f);
  return VX_ENUM(VX_TAG_NOTHING);
}

static V vx_list_drop(V count, V items) {
  int64_t n = vx_int(count);
  vx_drop(count);
  while (n > 0 && items != VX_NIL) {
    V rest = VX_F(items, 1);
    vx_dup(rest);
    vx_drop(items);
    items = rest;
    n--;
  }
  return items;
}

/* The unique cells at the front of [a] are kept and linked to [b]; the
   first shared cell and those after it are copied. */
static V vx_list_append(V a, V b) {
  V *end = &a;
  while (*end != VX_NIL && vx_unique(*end)) {
    VX_IN_DEBUG(vx_reused++);
    end = &VX_F(*end, 1);
  }
  V shared = *end;
  for (V cell = shared; cell != VX_NIL; cell = VX_F(cell, 1)) {
    vx_dup(VX_F(cell, 0));
    V copy = vx_cons(0, VX_F(cell, 0), VX_NIL);
    *end = copy;
    end = &VX_F(copy, 1);
  }
  *end = b;
  vx_drop(shared);
  return a;
}

static V vx_parse_int(V text) {
  const char *s = vx_txt(text)->bytes;
  int64_t len = vx_txt(text)->len, i = 0;
  int negative = len > 0 && s[0] == '-';
  if (negative) i = 1;
  if (i == len) return VX_ENUM(VX_TAG_NOTHING);
  uint64_t limit = negative ? (uint64_t)INT64_MAX + 1 : (uint64_t)INT64_MAX;
  uint64_t n = 0;
  for (; i < len; i++) {
    if (s[i] < '0' || s[i] > '9') return VX_ENUM(VX_TAG_NOTHING);
    unsigned d = (unsigned)(s[i] - '0');
    if (n > (limit - d) / 10) return VX_ENUM(VX_TAG_NOTHING);
    n = n * 10 + d;
  }
  return vx_just(vx_mkint(negative ? (int64_t)(0 - n) : (int64_t)n));
}

static int vx_is_digit(char c) { return c >= '0' && c <= '9'; }

/* The JSON number grammar of RFC 8259, then strtod for the correctly rounded
   double. The grammar check keeps out what strtod would also take: spaces,
   '+', inf, nan, hex and a zero byte. */
static V vx_parse_float(V text) {
  const char *s = vx_txt(text)->bytes;
  int64_t len = vx_txt(text)->len, i = 0;
  if (i < len && s[i] == '-') i++;
  if (i < len && s[i] == '0') i++;
  else if (i < len && vx_is_digit(s[i]))
    while (i < len && vx_is_digit(s[i])) i++;
  else return VX_ENUM(VX_TAG_NOTHING);
  if (i < len && s[i] == '.') {
    if (++i >= len || !vx_is_digit(s[i])) return VX_ENUM(VX_TAG_NOTHING);
    while (i < len && vx_is_digit(s[i])) i++;
  }
  if (i < len && (s[i] == 'e' || s[i] == 'E')) {
    i++;
    if (i < len && (s[i] == '+' || s[i] == '-')) i++;
    if (i >= len || !vx_is_digit(s[i])) return VX_ENUM(VX_TAG_NOTHING);
    while (i < len && vx_is_digit(s[i])) i++;
  }
  if (i != len) return VX_ENUM(VX_TAG_NOTHING);
  double d = strtod(s, NULL);
  if (isinf(d)) return VX_ENUM(VX_TAG_NOTHING);
  return vx_just(vx_mkfloat(d));
}
