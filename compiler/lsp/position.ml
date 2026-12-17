type source = { text : string; starts : int array }

let source_of text =
  let starts = ref [ 0 ] in
  String.iteri
    (fun index c -> if c = '\n' then starts := (index + 1) :: !starts)
    text;
  { text; starts = Array.of_list (List.rev !starts) }

let utf8_width lead =
  if lead < 0x80 then 1
  else if lead < 0xE0 then 2
  else if lead < 0xF0 then 3
  else 4

(* A code point beyond the Basic Multilingual Plane takes two UTF-16 units. *)
let utf16_width lead = if lead >= 0xF0 then 2 else 1

let position { text; starts } offset =
  let offset = max 0 (min offset (String.length text)) in
  let rec line_of low high =
    if low >= high then low
    else
      let middle = (low + high + 1) / 2 in
      if starts.(middle) <= offset then line_of middle high
      else line_of low (middle - 1)
  in
  let line = line_of 0 (Array.length starts - 1) in
  let units = ref 0 in
  for index = starts.(line) to offset - 1 do
    let code = Char.code text.[index] in
    if code land 0xC0 <> 0x80 then units := !units + utf16_width code
  done;
  Json.Object [ ("line", Int line); ("character", Int !units) ]

let offset { text; starts } ~line ~character =
  let length = String.length text in
  if line >= Array.length starts then length
  else
    let rec walk index units =
      if units >= character || index >= length || text.[index] = '\n' then index
      else
        let code = Char.code text.[index] in
        walk (min length (index + utf8_width code)) (units + utf16_width code)
    in
    walk starts.(line) 0

let range source ({ start; stop } : Span.t) =
  Json.Object
    [ ("start", position source start); ("end", position source stop) ]
