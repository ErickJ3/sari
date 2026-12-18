type result = {
  files : (string * string * Diagnostic.t list) list;
  modules : Typed.module_ list;
  envs : Resolve.env list;
}

val providers : Loader.root list -> result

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

val package :
  ?std:(string * string) list ->
  ?packages:(string -> (string * string) list) ->
  ?buffer:(string -> string option) ->
  ?root:string ->
  entry:(string -> bool) ->
  (string * string) list ->
  result
(** One program of the given (path, source) roots, each module checked once. Its
    files and modules start with the roots, in their order. A [main] is checked
    as the entry only in the roots whose path [entry] accepts. *)

val module_of : string -> string
