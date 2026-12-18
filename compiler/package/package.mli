val manifest_file : string
val lock_file : string
val has_manifest : string -> bool

val enclosing : string -> string option
(** The directory of the nearest [voxi.pkg] in the directory or above it. *)

val root : string -> string option
(** The directory of the nearest [voxi.pkg] that encloses the file, if any. *)

val sources : string -> string list
(** The [.voxi] files of the package at the root, sorted by their path from it,
    which stays their prefix: nested packages, hidden entries, the cache and
    linked directories are left out. *)

val packages : string -> (string -> (string * string) list, string) result
val fetch : string -> (unit, string) result
val init : string -> (unit, string) result
val fetch_locked : string -> (unit, string) result
val update : string -> string -> (unit, string) result
