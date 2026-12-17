exception Constant_cycle of string

val has_main : Typed.module_ list -> bool
val run_main : Typed.module_ list -> string list -> unit
val tests : Typed.module_ list -> (string * (unit -> bool)) list
val missing : Typed.module_ list -> Typed.id list
