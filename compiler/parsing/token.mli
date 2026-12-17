type t =
  | Lower of string
  | Upper of string
  | Int of string
  | Float of string
  | Text of string
  | Keyword of string
  | Symbol of string
  | Newline
  | Indent
  | Dedent
  | Eof

val keywords : string list
val show : t -> string
