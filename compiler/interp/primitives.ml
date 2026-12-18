open Value

(* IEEE on every Float, at any depth: [Just nan == Just nan] is false. *)
let rec equal a b =
  match (a, b) with
  | Int a, Int b -> Int64.equal a b
  | Float a, Float b -> a = b
  | Text a, Text b | Bytes a, Bytes b -> String.equal a b
  | Unit, Unit -> true
  | Tuple a, Tuple b | List a, List b -> List.equal equal a b
  | Data a, Data b -> a.tag = b.tag && List.equal equal a.arguments b.arguments
  | _ -> false

(* A total order: [-0.0] equals [0.0], NaN equals NaN and is above all. *)
let compare_float a b =
  match (Float.is_nan a, Float.is_nan b) with
  | true, true -> 0
  | true, false -> 1
  | false, true -> -1
  | false, false -> if a < b then -1 else if a > b then 1 else 0

(* The shortest digits that read back, written without an exponent, since a
   Sari float literal has none. *)
let show_float x =
  if Float.is_nan x then "nan"
  else if x = Float.infinity then "inf"
  else if x = Float.neg_infinity then "-inf"
  else
    let rec shortest precision =
      let text = Printf.sprintf "%.*e" (precision - 1) x in
      if precision = 17 || float_of_string text = x then text
      else shortest (precision + 1)
    in
    let text = shortest 1 in
    let negative = text.[0] = '-' in
    let text =
      if negative then String.sub text 1 (String.length text - 1) else text
    in
    let e = String.index text 'e' in
    let digits =
      String.concat "" (String.split_on_char '.' (String.sub text 0 e))
    in
    let point =
      1 + int_of_string (String.sub text (e + 1) (String.length text - e - 1))
    in
    let count = String.length digits in
    let whole, fraction =
      if point <= 0 then ("0", String.make (-point) '0' ^ digits)
      else if point >= count then (digits ^ String.make (point - count) '0', "0")
      else (String.sub digits 0 point, String.sub digits point (count - point))
    in
    (if negative then "-" else "") ^ whole ^ "." ^ fraction

let parse_int text =
  let digits =
    if String.starts_with ~prefix:"-" text then
      String.sub text 1 (String.length text - 1)
    else text
  in
  if digits <> "" && String.for_all (fun c -> c >= '0' && c <= '9') digits then
    Int64.of_string_opt text
  else None

(* The JSON number grammar of RFC 8259, checked before float_of_string,
   which would also take '_', spaces, '+', inf, nan and hex. *)
let parse_float text =
  let length = String.length text in
  let is_digit i = i < length && text.[i] >= '0' && text.[i] <= '9' in
  let rec digits i = if is_digit i then digits (i + 1) else i in
  let skip c i = if i < length && text.[i] = c then i + 1 else i in
  let some_digits i = if is_digit i then Some (digits i) else None in
  let integer i =
    if i < length && text.[i] = '0' then Some (i + 1) else some_digits i
  in
  let fraction i =
    if i < length && text.[i] = '.' then some_digits (i + 1) else Some i
  in
  let exponent i =
    if i < length && (text.[i] = 'e' || text.[i] = 'E') then
      let i = i + 1 in
      some_digits
        (if i < length && (text.[i] = '+' || text.[i] = '-') then i + 1 else i)
    else Some i
  in
  match Option.bind (Option.bind (integer (skip '-' 0)) fraction) exponent with
  | Some i when i = length ->
      let x = float_of_string text in
      if Float.is_finite x then Some x else None
  | _ -> None

(* Relies on every text being valid UTF-8, as the lexer, the arguments of
   main, Files.read and Stdin.line guarantee: runtime/text.c decodes without
   validating, and on malformed bytes the two would disagree. *)
let scalars text =
  let rec next index total f =
    if index >= String.length text then total
    else
      let decoded = String.get_utf_8_uchar text index in
      next
        (index + Uchar.utf_decode_length decoded)
        (f total (Uchar.to_int (Uchar.utf_decode_uchar decoded)))
        f
  in
  next 0

(* The range check comes first: Int64.to_int drops the top bit. *)
let from_scalar code =
  if code >= 0L && code <= 0x10FFFFL && Uchar.is_valid (Int64.to_int code) then (
    let buffer = Buffer.create 4 in
    Buffer.add_utf_8_uchar buffer (Uchar.of_int (Int64.to_int code));
    Some (Buffer.contents buffer))
  else None

let slice start stop text =
  let length = String.length text in
  let rec next index =
    if index < length && Char.code text.[index] land 0xC0 = 0x80 then
      next (index + 1)
    else index
  in
  let rec walk count index first =
    let first = if count = start then index else first in
    if count = stop then Some (String.sub text first (index - first))
    else if index >= length then None
    else walk (Int64.succ count) (next (index + 1)) first
  in
  if start < 0L || stop < start then None else walk 0L 0 0

let byte_at offset s =
  if offset >= 0L && offset < Int64.of_int (String.length s) then
    Some (Int64.of_int (Char.code s.[Int64.to_int offset]))
  else None

let byte_range ?(on_boundary = fun _ -> true) start stop s =
  if
    start >= 0L && stop >= start
    && stop <= Int64.of_int (String.length s)
    && on_boundary start && on_boundary stop
  then
    Some
      (String.sub s (Int64.to_int start) (Int64.to_int (Int64.sub stop start)))
  else None

let byte_slice start stop text =
  let on_boundary offset =
    offset = Int64.of_int (String.length text)
    || Char.code text.[Int64.to_int offset] land 0xC0 <> 0x80
  in
  byte_range ~on_boundary start stop text

let first_invalid_utf_8 s =
  let rec from index =
    if index >= String.length s then None
    else
      let decoded = String.get_utf_8_uchar s index in
      if Uchar.utf_decode_is_valid decoded then
        from (index + Uchar.utf_decode_length decoded)
      else Some index
  in
  from 0

let bytes_of_list values =
  if List.for_all (fun n -> n >= 0L && n <= 255L) values then
    Some
      (String.of_seq
         (Seq.map (fun n -> Char.chr (Int64.to_int n)) (List.to_seq values)))
  else None

let hex s =
  String.concat ""
    (List.map
       (fun c -> Printf.sprintf "%02x" (Char.code c))
       (List.of_seq (String.to_seq s)))

let lines text =
  let len = String.length text in
  let rec from start acc =
    if start >= len then List.rev acc
    else
      match String.index_from_opt text start '\n' with
      | None -> List.rev (String.sub text start (len - start) :: acc)
      | Some feed ->
          let stop =
            if feed > start && text.[feed - 1] = '\r' then feed - 1 else feed
          in
          from (feed + 1) (String.sub text start (stop - start) :: acc)
  in
  from 0 []

let split_once separator text =
  let n = String.length separator and len = String.length text in
  let rec matches i k =
    k = n || (text.[i + k] = separator.[k] && matches i (k + 1))
  in
  let rec find i =
    if i + n > len then None
    else if matches i 0 then
      Some (String.sub text 0 i, String.sub text (i + n) (len - i - n))
    else find (i + 1)
  in
  find 0

let function1 f =
  Function (1, function [ a ] -> Done (f a) | _ -> assert false)

let function2 f =
  Function (2, function [ a; b ] -> Done (f a b) | _ -> assert false)

let function3 f =
  Function (3, function [ a; b; c ] -> Done (f a b c) | _ -> assert false)

let maybe make = function Some x -> !just (make x) | None -> !nothing
let int = function Int n -> n | _ -> assert false
let float = function Float x -> x | _ -> assert false
let text = function Text s -> s | _ -> assert false
let list = function List items -> items | _ -> assert false
let bytes = function Bytes s -> s | _ -> assert false

let rec drop count items =
  match items with
  | _ :: rest when count > 0L -> drop (Int64.pred count) rest
  | _ -> items

external fixed : int64 -> float -> string = "sari_float_fixed"

let float_integer rounding =
  function1 (fun value ->
      let x = rounding (float value) in
      if x >= -0x1p63 && x < 0x1p63 then !just (Int (Int64.of_float x))
      else !nothing)

let primitives =
  [
    ( "List.map",
      function2 (fun f items ->
          List (List.map (fun x -> apply f [ x ]) (list items))) );
    ( "List.map_together",
      function2 (fun f items ->
          List (List.map (fun x -> apply f [ x ]) (list items))) );
    ( "List.each",
      function2 (fun f items ->
          List.iter (fun x -> ignore (apply f [ x ])) (list items);
          Unit) );
    ( "List.fold",
      Function
        ( 3,
          function
          | [ f; initial; items ] ->
              Done
                (List.fold_left
                   (fun total x -> apply f [ total; x ])
                   initial (list items))
          | _ -> assert false ) );
    ( "List.find",
      function2 (fun f items ->
          match List.find_opt (fun x -> truth (apply f [ x ])) (list items) with
          | Some x -> !just x
          | None -> !nothing) );
    ( "List.drop",
      function2 (fun count items -> List (drop (int count) (list items))) );
    ( "Text.Parse.int",
      function1 (fun s ->
          match parse_int (text s) with
          | Some n -> !just (Int n)
          | None -> !nothing) );
    ( "Text.Parse.float",
      function1 (fun s ->
          match parse_float (text s) with
          | Some x -> !just (Float x)
          | None -> !nothing) );
    ("Float.from_int", function1 (fun n -> Float (Int64.to_float (int n))));
    ("Float.sqrt", function1 (fun x -> Float (Float.sqrt (float x))));
    ("Float.round", float_integer Float.round);
    ("Float.floor", float_integer Float.floor);
    ("Float.ceil", float_integer Float.ceil);
    ("Float.is_nan", function1 (fun x -> bool (Float.is_nan (float x))));
    ("Float.fixed", function2 (fun n x -> Text (fixed (int n) (float x))));
    ( "Text.byte_length",
      function1 (fun s -> Int (Int64.of_int (String.length (text s)))) );
    ( "Text.byte_at",
      function2 (fun offset s ->
          maybe (fun n -> Int n) (byte_at (int offset) (text s))) );
    ( "Text.length",
      function1 (fun s -> Int (scalars (text s) 0L (fun n _ -> Int64.succ n)))
    );
    ( "Text.fold",
      Function
        ( 3,
          function
          | [ f; initial; s ] ->
              Done
                (scalars (text s) initial (fun total code ->
                     apply f [ total; Int (Int64.of_int code) ]))
          | _ -> assert false ) );
    ( "Text.from_scalar",
      function1 (fun code ->
          match from_scalar (int code) with
          | Some s -> !just (Text s)
          | None -> !nothing) );
    ( "Text.slice",
      Function
        ( 3,
          function
          | [ start; stop; s ] ->
              Done
                (match slice (int start) (int stop) (text s) with
                | Some s -> !just (Text s)
                | None -> !nothing)
          | _ -> assert false ) );
    ( "Text.byte_slice",
      Function
        ( 3,
          function
          | [ start; stop; s ] ->
              Done
                (match byte_slice (int start) (int stop) (text s) with
                | Some s -> !just (Text s)
                | None -> !nothing)
          | _ -> assert false ) );
    ( "Text.lines",
      function1 (fun s -> List (List.map (fun l -> Text l) (lines (text s)))) );
    ( "Text.split_once",
      function2 (fun separator s ->
          match split_once (text separator) (text s) with
          | Some (before, after) -> !just (Tuple [ Text before; Text after ])
          | None -> !nothing) );
    (* String.trim drops the same five ASCII spaces as sr_text_trim. *)
    ("Text.trim", function1 (fun s -> Text (String.trim (text s))));
    ( "Text.join",
      function2 (fun separator parts ->
          Text (String.concat (text separator) (List.map text (list parts)))) );
    ( "Bytes.length",
      function1 (fun b -> Int (Int64.of_int (String.length (bytes b)))) );
    ( "Bytes.get",
      function2 (fun offset b ->
          maybe (fun n -> Int n) (byte_at (int offset) (bytes b))) );
    ( "Bytes.slice",
      function3 (fun start stop b ->
          maybe (fun s -> Bytes s) (byte_range (int start) (int stop) (bytes b)))
    );
    ( "Bytes.from_list",
      function1 (fun values ->
          maybe (fun s -> Bytes s) (bytes_of_list (List.map int (list values))))
    );
    ( "Bytes.to_list",
      function1 (fun b ->
          List
            (List.map
               (fun c -> Int (Int64.of_int (Char.code c)))
               (List.of_seq (String.to_seq (bytes b))))) );
    ("Bytes.from_text", function1 (fun s -> Bytes (text s)));
    ( "Bytes.concat",
      function1 (fun parts ->
          Bytes (String.concat "" (List.map bytes (list parts)))) );
    ( "Bytes.to_text",
      function1 (fun b ->
          let s = bytes b in
          match first_invalid_utf_8 s with
          | None -> !ok (Text s)
          | Some offset -> !err (Int (Int64.of_int offset))) );
  ]

let primitive_method class_ type_ name f = ((class_, type_, name), f)

let instance_primitives =
  let int_op name f =
    primitive_method "Prelude.Num" "Prelude.Int" name
      (function2 (fun a b -> Int (f (int a) (int b))))
  in
  let float_op name f =
    primitive_method "Prelude.Num" "Prelude.Float" name
      (function2 (fun a b -> Float (f (float a) (float b))))
  in
  let compare type_ f =
    primitive_method "Prelude.Ord" type_ "compare"
      (function2 (fun a b -> Int (Int64.of_int (f a b))))
  in
  [
    int_op "add" Int64.add;
    int_op "subtract" Int64.sub;
    int_op "multiply" Int64.mul;
    int_op "divide" (fun a b -> if b = 0L then 0L else Int64.div a b);
    int_op "remainder" (fun a b -> if b = 0L then a else Int64.rem a b);
    float_op "add" ( +. );
    float_op "subtract" ( -. );
    float_op "multiply" ( *. );
    float_op "divide" ( /. );
    float_op "remainder" Float.rem;
    compare "Prelude.Int" (fun a b -> Int64.compare (int a) (int b));
    compare "Prelude.Float" (fun a b -> compare_float (float a) (float b));
    compare "Prelude.Text" (fun a b ->
        Int.compare (String.compare (text a) (text b)) 0);
    primitive_method "Prelude.Append" "Prelude.Text" "append"
      (function2 (fun a b -> Text (text a ^ text b)));
    compare "Bytes.Bytes" (fun a b ->
        Int.compare (String.compare (bytes a) (bytes b)) 0);
    primitive_method "Prelude.Append" "Bytes.Bytes" "append"
      (function2 (fun a b -> Bytes (bytes a ^ bytes b)));
    primitive_method "Prelude.Show" "Bytes.Bytes" "show"
      (function1 (fun b -> Text (hex (bytes b))));
    primitive_method "Prelude.Append" "Prelude.List" "append"
      (function2 (fun a b -> List (list a @ list b)));
    primitive_method "Prelude.Show" "Prelude.Int" "show"
      (function1 (fun n -> Text (Int64.to_string (int n))));
    primitive_method "Prelude.Show" "Prelude.Float" "show"
      (function1 (fun x -> Text (show_float (float x))));
  ]
