(** A doc comment is the run of own-line comments right above a top-level
    signature, type, capability or class, or above an operation or method
    signature inside one, with no blank line in the run or before the
    declaration. *)

val describe : Interface.module_ -> string -> string option
(** The text of an export, operation or method of the module: its doc comment
    lines, then its signature or declaration. A capability or class shows its
    operations or methods, each with its own doc comment. *)

val show : Interface.module_ -> string
(** The text of every export of the module, in declaration order, separated by
    blank lines. *)

val load :
  packages:(string -> (string * string) list) ->
  root:string ->
  string ->
  (Interface.module_, string) result
(** The module of that name as a [use] in package root [root] reaches it: a
    standard module, a module of the package or one of a required package. *)
