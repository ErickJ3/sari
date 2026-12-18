type related = { path : string; span : Span.t; message : string }
(** Another place in the program that explains a diagnostic. [path] names its
    file the way the program's checked files are named, so it may point into
    another module. *)

type t = { span : Span.t; message : string; related : related list }

val make : Span.t -> string -> t

val by_start : t -> t -> int
(** Orders diagnostics by where they start, for a stable sort. *)
