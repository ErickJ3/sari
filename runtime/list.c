/* The head and tail of a cell the caller owns, which it gives up; a unique
   cell comes back as a token for the next cell. */
static V sr_uncons(V cell, V *head, V *tail) {
  *head = SR_F(cell, 0);
  *tail = SR_F(cell, 1);
  if (sr_unique(cell)) return cell;
  sr_dup(*head);
  sr_dup(*tail);
  sr_drop(cell);
  return 0;
}

SR_DEF V sr_list_map(V f, V items) {
  V result = SR_NIL, *end = &result;
  while (items != SR_NIL) {
    V x, rest;
    V token = sr_uncons(items, &x, &rest);
    sr_dup(f);
    V y = sr_call1(f, x);
    V cell = sr_cons(token, y, SR_NIL);
    *end = cell;
    end = &SR_F(cell, 1);
    items = rest;
  }
  sr_drop(f);
  return result;
}

SR_DEF V sr_list_each(V f, V items) {
  while (items != SR_NIL) {
    V x, rest;
    sr_free_token(sr_uncons(items, &x, &rest));
    sr_dup(f);
    sr_drop(sr_call1(f, x));
    items = rest;
  }
  sr_drop(f);
  return SR_UNIT;
}

SR_DEF V sr_list_fold(V f, V total, V items) {
  while (items != SR_NIL) {
    V x, rest;
    sr_free_token(sr_uncons(items, &x, &rest));
    sr_dup(f);
    total = sr_call2(f, total, x);
    items = rest;
  }
  sr_drop(f);
  return total;
}

SR_DEF V sr_list_find(V f, V items) {
  while (items != SR_NIL) {
    V x, rest;
    sr_free_token(sr_uncons(items, &x, &rest));
    sr_dup(f);
    sr_dup(x);
    if (sr_call1(f, x) == SR_TRUE) {
      sr_drop(f);
      sr_drop(rest);
      return sr_just(x);
    }
    sr_drop(x);
    items = rest;
  }
  sr_drop(f);
  return SR_ENUM(SR_TAG_NOTHING);
}

SR_DEF V sr_list_drop(V count, V items) {
  int64_t n = sr_int(count);
  sr_drop(count);
  while (n > 0 && items != SR_NIL) {
    V rest = SR_F(items, 1);
    sr_dup(rest);
    sr_drop(items);
    items = rest;
    n--;
  }
  return items;
}

/* The unique cells at the front of [a] are kept and linked to [b]; the
   first shared cell and those after it are copied. */
SR_DEF V sr_list_append(V a, V b) {
  V *end = &a;
  while (*end != SR_NIL && sr_unique(*end)) {
    SR_IN_DEBUG(sr_reused++);
    end = &SR_F(*end, 1);
  }
  V shared = *end;
  for (V cell = shared; cell != SR_NIL; cell = SR_F(cell, 1)) {
    sr_dup(SR_F(cell, 0));
    V copy = sr_cons(0, SR_F(cell, 0), SR_NIL);
    *end = copy;
    end = &SR_F(copy, 1);
  }
  *end = b;
  sr_drop(shared);
  return a;
}

SR_DEF V sr_parse_int(V text) {
  const char *s = sr_txt(text)->bytes;
  int64_t len = sr_txt(text)->len, i = 0;
  int negative = len > 0 && s[0] == '-';
  if (negative) i = 1;
  if (i == len) return SR_ENUM(SR_TAG_NOTHING);
  uint64_t limit = negative ? (uint64_t)INT64_MAX + 1 : (uint64_t)INT64_MAX;
  uint64_t n = 0;
  for (; i < len; i++) {
    if (s[i] < '0' || s[i] > '9') return SR_ENUM(SR_TAG_NOTHING);
    unsigned d = (unsigned)(s[i] - '0');
    if (n > (limit - d) / 10) return SR_ENUM(SR_TAG_NOTHING);
    n = n * 10 + d;
  }
  return sr_just(sr_mkint(negative ? (int64_t)(0 - n) : (int64_t)n));
}

static int sr_is_digit(char c) { return c >= '0' && c <= '9'; }

/* The JSON number grammar of RFC 8259, then strtod for the correctly rounded
   double. The grammar check keeps out what strtod would also take: spaces,
   '+', inf, nan, hex and a zero byte. */
SR_DEF V sr_parse_float(V text) {
  const char *s = sr_txt(text)->bytes;
  int64_t len = sr_txt(text)->len, i = 0;
  if (i < len && s[i] == '-') i++;
  if (i < len && s[i] == '0') i++;
  else if (i < len && sr_is_digit(s[i]))
    while (i < len && sr_is_digit(s[i])) i++;
  else return SR_ENUM(SR_TAG_NOTHING);
  if (i < len && s[i] == '.') {
    if (++i >= len || !sr_is_digit(s[i])) return SR_ENUM(SR_TAG_NOTHING);
    while (i < len && sr_is_digit(s[i])) i++;
  }
  if (i < len && (s[i] == 'e' || s[i] == 'E')) {
    i++;
    if (i < len && (s[i] == '+' || s[i] == '-')) i++;
    if (i >= len || !sr_is_digit(s[i])) return SR_ENUM(SR_TAG_NOTHING);
    while (i < len && sr_is_digit(s[i])) i++;
  }
  if (i != len) return SR_ENUM(SR_TAG_NOTHING);
  double d = strtod(s, NULL);
  if (isinf(d)) return SR_ENUM(SR_TAG_NOTHING);
  return sr_just(sr_mkfloat(d));
}
