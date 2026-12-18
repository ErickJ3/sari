type source
(** A source text with its lines indexed once, for rendering many errors. *)

val index : string -> source

val short : path:string -> source -> Span.t -> string -> string
(** [short ~path source span message] is ["FILE:LINE:COLUMN: message\n"], the
    column counted in bytes from 1. *)

val rich : path:string -> source -> Span.t -> string -> string
(** The short line followed by the span's source line with a caret underline. *)

val diagnostic :
  render:(path:string -> source -> Span.t -> string -> string) ->
  sources:(string -> source option) ->
  path:string ->
  Diagnostic.t ->
  string
(** The diagnostic rendered by [render] ([short] or [rich]), then each related
    location the same way as ["note: message"]. A file [sources] does not know
    gets ["FILE: message\n"] alone. *)
