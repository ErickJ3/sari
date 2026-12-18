type failure = No_compiler of string | Compiler_failed

(* [f ()], with SIGINT, SIGTERM and SIGHUP deferred: one of them stops the C
   compilers and unwinds [f] at its next compiler start or wait, then ends
   the process with that signal once [f] has cleaned up. A signal ignored
   before stays ignored, and each keeps its earlier disposition after. *)
val deferring_signals : (unit -> 'a) -> 'a

val compile :
  ?libraries:string list ->
  debug:bool ->
  c_file:string ->
  output:string ->
  unit ->
  (unit, failure) result

val compile_units :
  ?libraries:string list ->
  debug:bool ->
  jobs:int ->
  directory:string ->
  units:string list ->
  output:string ->
  unit ->
  (unit, failure) result

val unwritable : string -> string option
