val parse : path:string -> string -> Ast.file * Diagnostic.t list
(** [path] names the file in the related locations of the errors. *)
