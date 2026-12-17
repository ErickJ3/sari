val manifest_file : string
val lock_file : string
val has_manifest : string -> bool
val packages : string -> (string -> (string * string) list, string) result
val fetch : string -> (unit, string) result
