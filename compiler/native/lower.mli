val missing : Typed.module_ list -> string list

type output = {
  fns : Ir.fn list;
  statics : string;
  constants : (string * string) list;
  widest : int;
  tags : (string, int) Hashtbl.t;
  next_var : Ir.var;
}

val program : Typed.module_ list -> main:string * string list -> output
