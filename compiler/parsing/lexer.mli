type output = {
  tokens : (Token.t * Span.t) list;
  errors : (Span.t * string) list;
  comments : Span.t list;
}

val tokenize : string -> output
val is_upper : char -> bool
val is_utf8_continuation : char -> bool
