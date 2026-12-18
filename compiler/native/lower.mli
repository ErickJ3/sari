val missing : Typed.module_ list -> string list

type output = {
  fns : Ir.fn list;
  statics : Ir.static list;
  constants : (string * string) list;
  widest : int;
  tags : (string, int) Hashtbl.t;
  next_var : Ir.var;
  own : int;
  foreign : Foreign_binding.t list;
}

(* A cell the runtime's header cannot describe: a constructor with fields
   past the first [0xFFFB] of its type, or more than [0xFFFF] fields or
   captures in one cell. The message names the type, constructor or
   function. *)
exception Too_large of string

val program : Typed.module_ list -> main:string * string list -> output
