val write_all : Unix.file_descr -> string -> unit
(** Writes the whole text, looping over short writes; raises [Unix_error] on the
    first failure. *)

val unchanged : Unix.stats -> Unix.stats -> bool
(** Whether two stats of a path show the same file with the same contents, as
    far as device, inode, size and modification and change times tell. *)

val replace : string -> Unix.stats -> string -> (unit, string) result
(** [replace path stats text] puts [text] in place of the regular file [path],
    which [stats] describes as it was read, keeping its permissions. It writes a
    hidden temporary file beside it and renames that over it, so the file is
    either old or new, never partly written. It writes nothing when the file no
    longer matches [stats], and leaves no temporary file on an error. *)
