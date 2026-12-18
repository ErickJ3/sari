val canonical : string -> string

val cycle : string -> string list option
(** The modules of the cycle an [import cycle] message names, each once,
    starting at the least name, so that the same cycle reached from any of its
    modules gives the same list. [None] for any other message. *)

val load :
  std:(string * string) list ->
  packages:(string -> (string * string) list) ->
  buffer:(string -> string option) ->
  root:string ->
  string ->
  string ->
  Interface.module_ * Interface.module_ list
