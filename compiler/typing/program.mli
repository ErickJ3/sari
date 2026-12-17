type result = {
  files : (string * string * (Span.t * string) list) list;
  modules : Typed.module_ list;
  envs : Resolve.env list;
}

val program :
  ?std:(string * string) list ->
  ?packages:(string -> (string * string) list) ->
  ?buffer:(string -> string option) ->
  string ->
  string ->
  result

val module_of : string -> string
