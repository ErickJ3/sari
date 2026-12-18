type output = {
  tokens : (Token.t * Span.t) list;
  errors : Diagnostic.t list;
  comments : Span.t list;
}

val tokenize : path:string -> string -> output
(** [path] names the file in the related locations of the errors. *)

val width : string -> int
(** The column, counted from 0, that a line's leading blanks reach, a tab
    reaching the next multiple of 8. *)

val tab_columns : bool -> string
(** What layout messages add to their column numbers when tabs indent a line
    they count. *)

val is_upper : char -> bool
val is_utf8_continuation : char -> bool
