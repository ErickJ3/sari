type failure = No_compiler of string | Compiler_failed

val compile : c_file:string -> output:string -> (unit, failure) result
val unwritable : string -> string option
