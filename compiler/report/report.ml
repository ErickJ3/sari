type source = { text : string; starts : int array }

let index text =
  let starts = ref [ 0 ] in
  String.iteri
    (fun offset c -> if c = '\n' then starts := (offset + 1) :: !starts)
    text;
  { text; starts = Array.of_list (List.rev !starts) }

let line_of { starts; _ } offset =
  let rec search low high =
    if low >= high then low
    else
      let middle = (low + high + 1) / 2 in
      if starts.(middle) <= offset then search middle high
      else search low (middle - 1)
  in
  search 0 (Array.length starts - 1)

let line_end { text; starts } line =
  let next =
    if line + 1 < Array.length starts then starts.(line + 1) - 1
    else String.length text
  in
  if next > starts.(line) && text.[next - 1] = '\r' then next - 1 else next

let clamp low high value = max low (min high value)

let short ~path source ({ start; _ } : Span.t) message =
  let offset = clamp 0 (String.length source.text) start in
  let line = line_of source offset in
  Printf.sprintf "%s:%d:%d: %s\n" path (line + 1)
    (offset - source.starts.(line) + 1)
    message

let tab_stop = 4
let within low high code = code >= low && code <= high

let emoji code =
  within 0x1F300 0x1F64F code
  || within 0x1F680 0x1F6FF code
  || within 0x1F900 0x1FAFF code
  || within 0x2600 0x27BF code

let regional_indicator = within 0x1F1E6 0x1F1FF
let zero_width_joiner = 0x200D

(* A scalar that never takes a column of its own: combining marks, variation
   selectors and the zero-width (non-)joiner. *)
let zero_width code =
  within 0x0300 0x036F code || within 0x1AB0 0x1AFF code
  || within 0x1DC0 0x1DFF code || within 0x20D0 0x20FF code
  || within 0xFE20 0xFE2F code || within 0xFE00 0xFE0F code
  || within 0xE0100 0xE01EF code
  || within 0x200C 0x200D code

(* shortcut: covers the common wide, combining and emoji blocks only, so marks of
   other scripts and text-default symbols such as U+2764 count one column;
   switch to the Unicode width tables if those show up in errors *)
(* [previous] is the scalar before, or -1 after one that closed a cluster. A
   ZWJ sequence, an emoji with its skin tone and a flag (two regional
   indicators) each make one cluster two columns wide. *)
let width ~previous code =
  if zero_width code then 0
  else if previous = zero_width_joiner && emoji code then 0
  else if within 0x1F3FB 0x1F3FF code && emoji previous then 0
  else if regional_indicator code && regional_indicator previous then 0
  else if
    List.exists
      (fun (low, high) -> within low high code)
      [
        (0x1100, 0x115F);
        (0x2E80, 0xA4CF);
        (0xAC00, 0xD7A3);
        (0xF900, 0xFAFF);
        (0xFE30, 0xFE4F);
        (0xFF00, 0xFF60);
        (0xFFE0, 0xFFE6);
        (0x1F1E6, 0x1F1FF);
        (0x1F300, 0x1F64F);
        (0x1F680, 0x1F6FF);
        (0x1F900, 0x1FAFF);
        (0x20000, 0x3FFFD);
      ]
  then 2
  else 1

(* The line between [first] and [last] with its tabs expanded, and the display
   column of every byte offset from [first] to [last] inclusive. *)
let display text first last =
  let shown = Buffer.create (last - first) in
  let columns = Array.make (last - first + 1) 0 in
  let rec walk offset column previous =
    if offset >= last then columns.(last - first) <- column
    else
      let decoded = String.get_utf_8_uchar text offset in
      let length = min (Uchar.utf_decode_length decoded) (last - offset) in
      Array.fill columns (offset - first) length column;
      let code = Uchar.to_int (Uchar.utf_decode_uchar decoded) in
      let next =
        if code = Char.code '\t' then ((column / tab_stop) + 1) * tab_stop
        else column + width ~previous code
      in
      if code = Char.code '\t' then
        Buffer.add_string shown (String.make (next - column) ' ')
      else Buffer.add_string shown (String.sub text offset length);
      let closes_flag =
        regional_indicator code && regional_indicator previous
      in
      walk (offset + length) next (if closes_flag then -1 else code)
  in
  walk first 0 (-1);
  (Buffer.contents shown, columns)

(*      |
     12 |   port = try field pairs "port"
        |          ^^^^^^^^^^^^^^^^^^^^^^^ *)
let rich ~path source ({ start; stop } : Span.t) message =
  let length = String.length source.text in
  let start = clamp 0 length start in
  let stop = clamp start length stop in
  let line = line_of source start in
  let first = source.starts.(line) and last = line_end source line in
  let shown, columns = display source.text first last in
  let from = columns.(min start last - first) in
  let upto = columns.(min stop last - first) in
  let last_line = if stop > start then line_of source (stop - 1) else line in
  let continues =
    if last_line > line then
      Printf.sprintf " continues to line %d" (last_line + 1)
    else ""
  in
  let number = string_of_int (line + 1) in
  let gutter = String.make (String.length number) ' ' in
  Printf.sprintf "%s%s |\n%s | %s\n%s | %s%s%s\n"
    (short ~path source { start; stop } message)
    gutter number shown gutter (String.make from ' ')
    (String.make (max 1 (upto - from)) '^')
    continues

let diagnostic ~render ~sources ~path
    ({ span; message; related } : Diagnostic.t) =
  let at path span message =
    match sources path with
    | Some source -> render ~path source span message
    | None -> Printf.sprintf "%s: %s\n" path message
  in
  String.concat ""
    (at path span message
    :: List.map
         (fun ({ path; span; message } : Diagnostic.related) ->
           at path span ("note: " ^ message))
         related)
