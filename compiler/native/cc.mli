type failure = No_compiler of string | Compiler_failed

val compile :
  ?libraries:string list ->
  c_file:string ->
  output:string ->
  unit ->
  (unit, failure) result

val unwritable : string -> string option
