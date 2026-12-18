val manifest_file : string
val lock_file : string
val has_manifest : string -> bool

val root : string -> string option
(** The directory of the nearest [voxi.pkg] that encloses the file, if any. *)

val packages : string -> (string -> (string * string) list, string) result
val fetch : string -> (unit, string) result
val init : string -> (unit, string) result
val fetch_locked : string -> (unit, string) result
val update : string -> string -> (unit, string) result
