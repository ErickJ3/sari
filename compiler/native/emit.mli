val main_of : Typed.module_ list -> (string * string list) option

val c_program :
  debug:bool -> Typed.module_ list -> main:string * string list -> string
