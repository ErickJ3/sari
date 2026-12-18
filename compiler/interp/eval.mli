exception Constant_cycle of string

val has_main : Typed.module_ list -> bool
val run_main : Typed.module_ list -> string list -> int

type verdict = Passed | Failed | Unequal of string * string

val tests : Typed.module_ list -> (string * Span.t * (unit -> verdict)) list
val missing : Typed.module_ list -> Typed.id list
