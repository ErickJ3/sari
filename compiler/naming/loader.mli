val canonical : string -> string

type root =
  | File of (string * string)
  | Provider of string * string
  | Std of string

val load :
  std:(string * string) list ->
  packages:(string -> (string * string) list) ->
  buffer:(string -> string option) ->
  root:string ->
  root list ->
  Interface.module_ * Interface.module_ list
(** The prelude, then the modules of the given (path, source) roots in their
    order, then every module they load. An import cycle is reported where each
    root would close it walking its imports alone, once, from the first root
    that reaches it. *)
