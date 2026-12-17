type state = {
  source : string;
  token_starts : int array;
  mutable comments : Span.t list;
  mutable last : int;
  mutable hoisted : Span.t list;
}

val newline_between : state -> int -> int -> bool
val hoist : state -> int -> unit

val sequence :
  ?final:bool -> state -> (Span.t * (unit -> Doc.doc)) list -> Doc.doc

val attachments : string -> Ast.file -> (int * string) list
