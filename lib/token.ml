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

let keywords =
  [
    "use";
    "as";
    "type";
    "capability";
    "class";
    "instance";
    "test";
    "when";
    "is";
    "if";
    "then";
    "else";
    "with";
    "where";
    "and";
    "or";
    "not";
    "try";
  ]

let show = function
  | Lower name | Upper name | Keyword name | Symbol name -> name
  | Int digits | Float digits -> digits
  | Text content -> "\"" ^ content ^ "\""
  | Newline -> "NEWLINE"
  | Indent -> "INDENT"
  | Dedent -> "DEDENT"
  | Eof -> "EOF"
