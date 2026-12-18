type failure = No_compiler of string | Compiler_failed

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
  directory:string ->
  units:string list ->
  output:string ->
  unit ->
  (unit, failure) result

val unwritable : string -> string option
