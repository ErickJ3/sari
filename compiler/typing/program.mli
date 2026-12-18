type result = {
  files : (string * string * Diagnostic.t list) list;
  modules : Typed.module_ list;
  envs : Resolve.env list;
}

val program :
  ?std:(string * string) list ->
  ?packages:(string -> (string * string) list) ->
  ?buffer:(string -> string option) ->
  ?root:string ->
  ?entry:bool ->
  string ->
  string ->
  result
(** With [~entry:false], a [main] of the file is an ordinary function. *)

val module_of : string -> string
