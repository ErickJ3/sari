(* A document in the style of Wadler's "prettier printer". A group prints on
   one line when it fits, otherwise each of its own [Line]s becomes a line
   break. A [Nest] indents the lines it breaks by two more spaces. *)
type doc =
  | Text of string
  | Line of string
  | Hard
  | Blank
  | Trailing of string
  | Nest of doc
  | Group of doc
  | Cat of doc list

let width = 80

let display_length text =
  let length = ref 0 in
  String.iter
    (fun character ->
      if not (Lexer.is_utf8_continuation character) then incr length)
    text;
  !length

let spread indent flat docs = List.map (fun doc -> (indent, flat, doc)) docs

let rec fits room = function
  | _ when room < 0 -> false
  | [] -> true
  | (indent, flat, doc) :: rest -> (
      match doc with
      | Text text -> fits (room - display_length text) rest
      | Line text when flat -> fits (room - display_length text) rest
      | Line _ | Trailing _ -> true
      | Hard | Blank -> not flat
      | Nest doc -> fits room ((indent + 2, flat, doc) :: rest)
      | Group doc -> fits room ((indent, flat, doc) :: rest)
      | Cat docs -> fits room (spread indent flat docs @ rest))

let render doc =
  let buffer = Buffer.create 4096 in
  let rec go column = function
    | [] -> ()
    | (indent, flat, doc) :: rest -> (
        match doc with
        | Text text | Trailing text ->
            Buffer.add_string buffer text;
            go (column + display_length text) rest
        | Line text when flat ->
            Buffer.add_string buffer text;
            go (column + display_length text) rest
        | Line _ | Hard ->
            Buffer.add_char buffer '\n';
            Buffer.add_string buffer (String.make indent ' ');
            go indent rest
        | Blank ->
            Buffer.add_char buffer '\n';
            go 0 rest
        | Nest doc -> go column ((indent + 2, flat, doc) :: rest)
        | Group doc ->
            let flat =
              flat || fits (width - column) ((indent, true, doc) :: rest)
            in
            go column ((indent, flat, doc) :: rest)
        | Cat docs -> go column (spread indent flat docs @ rest))
  in
  go 0 [ (0, false, doc) ];
  Buffer.add_char buffer '\n';
  Buffer.contents buffer
