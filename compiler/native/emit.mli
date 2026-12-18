val main_of : Typed.module_ list -> (string * string list) option

(* Whether [main] receives the real Net handler, which needs libcurl, and
   the C compiler flags that link it. *)
val uses_net : string * string list -> bool
val net_flags : string list

val c_program :
  debug:bool -> Typed.module_ list -> main:string * string list -> string

(* The same program as C files that compile apart and link together: a
   header that every unit includes, the runtime's owner and at most [count]
   units of generated code, by file name. *)
val c_units :
  debug:bool ->
  count:int ->
  Typed.module_ list ->
  main:string * string list ->
  (string * string) list

(* The functions of the root module and the entry point, after [Lower]. *)
val ir_program : Typed.module_ list -> main:string * string list -> Ir.fn list

(* The same functions after [Perceus]: with their dups, drops and reuse. *)
val rc_program : Typed.module_ list -> main:string * string list -> Ir.fn list
