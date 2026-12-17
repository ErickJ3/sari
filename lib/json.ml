type t =
  | Null
  | Bool of bool
  | Int of int
  | Float of float
  | String of string
  | List of t list
  | Object of (string * t) list

exception Malformed of string

let add_utf8 buffer code = Buffer.add_utf_8_uchar buffer (Uchar.of_int code)

(* Every byte sequence that is not UTF-8 becomes U+FFFD, in what is read and
   in what is written, so a client never sees bytes it cannot decode. *)
let valid_utf8 text =
  if String.is_valid_utf_8 text then text
  else
    let buffer = Buffer.create (String.length text) in
    let rec go index =
      if index < String.length text then (
        let decoded = String.get_utf_8_uchar text index in
        Buffer.add_utf_8_uchar buffer (Uchar.utf_decode_uchar decoded);
        go (index + Uchar.utf_decode_length decoded))
    in
    go 0;
    Buffer.contents buffer

let parse text =
  let length = String.length text and index = ref 0 in
  let fail message =
    raise (Malformed (Printf.sprintf "%s at offset %d" message !index))
  in
  let peek () = if !index < length then text.[!index] else '\000' in
  let rec skip_space () =
    match peek () with
    | ' ' | '\t' | '\n' | '\r' ->
        incr index;
        skip_space ()
    | _ -> ()
  in
  let expect character =
    if peek () <> character then fail (Printf.sprintf "expected '%c'" character);
    incr index
  in
  let literal word value =
    if
      !index + String.length word <= length
      && String.sub text !index (String.length word) = word
    then (
      index := !index + String.length word;
      value)
    else fail "unexpected word"
  in
  let hex4 () =
    let is_hex = function
      | '0' .. '9' | 'a' .. 'f' | 'A' .. 'F' -> true
      | _ -> false
    in
    if
      !index + 4 > length
      || not (String.for_all is_hex (String.sub text !index 4))
    then fail "bad \\u escape";
    index := !index + 4;
    int_of_string ("0x" ^ String.sub text (!index - 4) 4)
  in
  let is_low code = code >= 0xDC00 && code <= 0xDFFF in
  let code_point () =
    let high = hex4 () in
    if high >= 0xD800 && high <= 0xDBFF then (
      if !index + 1 < length && peek () = '\\' && text.[!index + 1] = 'u' then
        index := !index + 2
      else fail "unpaired surrogate";
      let low = hex4 () in
      if not (is_low low) then fail "unpaired surrogate";
      0x10000 + ((high - 0xD800) lsl 10) + (low - 0xDC00))
    else if is_low high then fail "unpaired surrogate"
    else high
  in
  let string () =
    expect '"';
    let buffer = Buffer.create 16 in
    let rec go () =
      if !index >= length then fail "unterminated string";
      let character = text.[!index] in
      incr index;
      match character with
      | '"' -> valid_utf8 (Buffer.contents buffer)
      | '\\' ->
          let escaped = peek () in
          incr index;
          (match escaped with
          | '"' | '\\' | '/' -> Buffer.add_char buffer escaped
          | 'b' -> Buffer.add_char buffer '\b'
          | 'f' -> Buffer.add_char buffer '\012'
          | 'n' -> Buffer.add_char buffer '\n'
          | 'r' -> Buffer.add_char buffer '\r'
          | 't' -> Buffer.add_char buffer '\t'
          | 'u' -> add_utf8 buffer (code_point ())
          | _ -> fail "bad escape");
          go ()
      | character when Char.code character < 0x20 ->
          fail "control character in string"
      | character ->
          Buffer.add_char buffer character;
          go ()
    in
    go ()
  in
  let number () =
    let start = !index in
    let rec scan () =
      match peek () with
      | '0' .. '9' | '-' | '+' | '.' | 'e' | 'E' ->
          incr index;
          scan ()
      | _ -> ()
    in
    scan ();
    let digits = String.sub text start (!index - start) in
    let integral =
      not (String.exists (fun c -> String.contains ".eE" c) digits)
    in
    match (int_of_string_opt digits, float_of_string_opt digits) with
    | Some value, _ when integral -> Int value
    | _, Some value when digits <> "" && digits.[0] <> '+' -> Float value
    | _ -> fail "bad number"
  in
  let rec value () =
    skip_space ();
    match peek () with
    | '{' ->
        incr index;
        skip_space ();
        if peek () = '}' then (
          incr index;
          Object [])
        else
          let rec members acc =
            skip_space ();
            let key = string () in
            skip_space ();
            expect ':';
            let item = value () in
            skip_space ();
            match peek () with
            | ',' ->
                incr index;
                members ((key, item) :: acc)
            | '}' ->
                incr index;
                Object (List.rev ((key, item) :: acc))
            | _ -> fail "expected ',' or '}'"
          in
          members []
    | '[' ->
        incr index;
        skip_space ();
        if peek () = ']' then (
          incr index;
          List [])
        else
          let rec items acc =
            let item = value () in
            skip_space ();
            match peek () with
            | ',' ->
                incr index;
                items (item :: acc)
            | ']' ->
                incr index;
                List (List.rev (item :: acc))
            | _ -> fail "expected ',' or ']'"
          in
          items []
    | '"' -> String (string ())
    | 't' -> literal "true" (Bool true)
    | 'f' -> literal "false" (Bool false)
    | 'n' -> literal "null" Null
    | '-' | '0' .. '9' -> number ()
    | _ -> fail "unexpected character"
  in
  let result = value () in
  skip_space ();
  if !index <> length then fail "trailing characters";
  result

let rec write buffer = function
  | Null -> Buffer.add_string buffer "null"
  | Bool value -> Buffer.add_string buffer (string_of_bool value)
  | Int value -> Buffer.add_string buffer (string_of_int value)
  | Float value -> Buffer.add_string buffer (Printf.sprintf "%.17g" value)
  | String text ->
      Buffer.add_char buffer '"';
      String.iter
        (function
          | '"' -> Buffer.add_string buffer "\\\""
          | '\\' -> Buffer.add_string buffer "\\\\"
          | '\n' -> Buffer.add_string buffer "\\n"
          | '\r' -> Buffer.add_string buffer "\\r"
          | '\t' -> Buffer.add_string buffer "\\t"
          | c when Char.code c < 0x20 ->
              Buffer.add_string buffer (Printf.sprintf "\\u%04x" (Char.code c))
          | c -> Buffer.add_char buffer c)
        (valid_utf8 text);
      Buffer.add_char buffer '"'
  | List items ->
      Buffer.add_char buffer '[';
      List.iteri
        (fun position item ->
          if position > 0 then Buffer.add_char buffer ',';
          write buffer item)
        items;
      Buffer.add_char buffer ']'
  | Object members ->
      Buffer.add_char buffer '{';
      List.iteri
        (fun position (key, item) ->
          if position > 0 then Buffer.add_char buffer ',';
          write buffer (String key);
          Buffer.add_char buffer ':';
          write buffer item)
        members;
      Buffer.add_char buffer '}'

let to_string value =
  let buffer = Buffer.create 256 in
  write buffer value;
  Buffer.contents buffer

let member key = function
  | Object members -> List.assoc_opt key members
  | _ -> None
