val canonical : string -> string

val load :
  std:(string * string) list ->
  packages:(string -> (string * string) list) ->
  buffer:(string -> string option) ->
  root:string ->
  string ->
  string ->
  Interface.module_ * Interface.module_ list
