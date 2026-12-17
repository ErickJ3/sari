(* [Ir] as text, one function per block. Variables are renumbered from 0
   in each function, in the order they appear. *)
val program : Ir.fn list -> string
