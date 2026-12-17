val main_of : Typed.module_ list -> (string * string list) option

val c_program :
  debug:bool -> Typed.module_ list -> main:string * string list -> string

(* The functions of the root module and the entry point, after [Lower]. *)
val ir_program : Typed.module_ list -> main:string * string list -> Ir.fn list

(* The same functions after [Perceus]: with their dups, drops and reuse. *)
val rc_program : Typed.module_ list -> main:string * string list -> Ir.fn list
