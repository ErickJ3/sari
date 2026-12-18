exception Constant_cycle of string

val has_main : Typed.module_ list -> bool
val run_main : Typed.module_ list -> string list -> int

type verdict = Passed | Failed | Unequal of string * string

val tests :
  Typed.module_ list ->
  Typed.module_ ->
  (string * Span.t * (unit -> verdict)) list
(** [tests modules] gives the tests of each module of the program [modules],
    which is loaded once, when the first of them runs. *)

val missing : Typed.module_ list -> Typed.id list
