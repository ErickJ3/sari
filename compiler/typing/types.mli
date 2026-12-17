type t =
  | Var of variable ref
  | Con of string
  | App of t * t
  | Arrow of t * t
  | Tuple of t list
  | Rigid of string
  | Error

and variable = Unbound of int | Link of t

val fresh : unit -> t
val unit : t
val int : t
val float : t
val text : t
val bool : t
val list : t -> t
val maybe : t -> t
val result : t -> t -> t
val repr : t -> t
val zonk : t -> t
val spine : t -> t * t list
val apply : t -> t list -> t
val substitute : (string * t) list -> t -> t

exception Mismatch

val erroneous : t -> bool
val unify : t -> t -> unit
val poison : t -> unit
val short : string -> string
val rigid_name : string -> string
val printer : unit -> t -> string
val show : t -> string
