type output = {
  tokens : (Token.t * Span.t) list;
  errors : Diagnostic.t list;
  comments : Span.t list;
}

(* Longer symbols come first so that "|>" is not read as "|" then ">". *)
let symbols =
  [
    "|>"; ">>"; "<<"; "->"; "=>"; "=="; "!="; "<="; ">="; "++";
    "="; "|"; ":"; ","; "."; "("; ")"; "["; "]"; "\\";
    "+"; "-"; "*"; "/"; "%"; "<"; ">";
  ]
[@@ocamlformat "disable"]

let continues_previous_line = function
  | Token.Symbol ("(" | ")" | "[" | "]" | "\\" | ".") -> false
  | Symbol _ | Keyword ("then" | "else" | "and" | "or") -> true
  | _ -> false

let is_lower_start character =
  (character >= 'a' && character <= 'z') || character = '_'

let is_upper character = character >= 'A' && character <= 'Z'
let is_digit character = character >= '0' && character <= '9'

let is_name_character character =
  is_lower_start character || is_upper character || is_digit character

let ends_operand character =
  is_name_character character || String.contains "\")]" character

let is_blank character = character = ' ' || character = '\t'

let width indentation =
  String.fold_left
    (fun width blank -> if blank = '\t' then (width / 8 * 8) + 8 else width + 1)
    0 indentation

let tab_columns tabbed =
  if tabbed then ", counting a tab to the next multiple of 8 columns" else ""

let is_utf8_continuation character = Char.code character land 0xC0 = 0x80

let tokenize ~path source =
  let length = String.length source in
  let tokens = ref [] and errors = ref [] and comments = ref [] in
  (* Each open block: its column, counted from 0, where its first line starts
     and whether tabs indent that line. *)
  let indents = ref [ (0, 0, false) ] and bracket_depth = ref 0 in
  let indent_of () =
    let column, _, _ = List.hd !indents in
    column
  in
  let peek index = if index < length then source.[index] else '\000' in
  let rec skip_while accepts index =
    if index < length && accepts source.[index] then
      skip_while accepts (index + 1)
    else index
  in
  let slice start stop = String.sub source start (stop - start) in
  let report start stop message =
    errors := Diagnostic.make { Span.start; stop } message :: !errors
  in
  let decode index = String.get_utf_8_uchar source index in
  let rec invalid_utf8_stop stop index =
    if index >= stop then index
    else
      let decoded = decode index in
      if Uchar.utf_decode_is_valid decoded then index
      else invalid_utf8_stop stop (index + Uchar.utf_decode_length decoded)
  in
  let rec check_utf8 start stop =
    if start < stop then (
      let decoded = decode start in
      if Uchar.utf_decode_is_valid decoded then
        check_utf8 (start + Uchar.utf_decode_length decoded) stop
      else
        let invalid_stop = invalid_utf8_stop stop start in
        report start invalid_stop "invalid UTF-8";
        check_utf8 invalid_stop stop)
  in
  let emit token start stop =
    (match token with
    | Token.Symbol ("(" | "[") -> incr bracket_depth
    | Symbol (")" | "]") -> bracket_depth := max 0 (!bracket_depth - 1)
    | _ -> ());
    tokens := (token, { Span.start; stop }) :: !tokens
  in
  let rec closing_quote index =
    if index >= length then None
    else
      match source.[index] with
      | '"' -> Some index
      | '\n' -> None
      | '\\' when peek (index + 1) <> '\n' -> closing_quote (index + 2)
      | _ -> closing_quote (index + 1)
  in
  let symbol_at start symbol =
    let size = String.length symbol in
    start + size <= length && String.sub source start size = symbol
  in
  let starts_negative_literal start =
    source.[start] = '-'
    && is_digit (peek (start + 1))
    && not (start > 0 && ends_operand source.[start - 1])
  in
  let read_token start =
    let first = source.[start] in
    if is_lower_start first then
      let stop = skip_while is_name_character start in
      let name = slice start stop in
      let token =
        if List.mem name Token.keywords then Token.Keyword name else Lower name
      in
      (Some token, stop)
    else if is_upper first then
      let stop = skip_while is_name_character start in
      (Some (Token.Upper (slice start stop)), stop)
    else if is_digit first || starts_negative_literal start then
      let digits = if first = '-' then start + 1 else start in
      let integer_stop = skip_while (fun c -> is_digit c || c = '_') digits in
      if peek integer_stop = '.' && is_digit (peek (integer_stop + 1)) then
        let stop = skip_while is_digit (integer_stop + 1) in
        (Some (Token.Float (slice start stop)), stop)
      else (Some (Token.Int (slice start integer_stop)), integer_stop)
    else if first = '"' then (
      match closing_quote (start + 1) with
      | Some closing ->
          check_utf8 (start + 1) closing;
          (Some (Token.Text (slice (start + 1) closing)), closing + 1)
      | None ->
          let stop = skip_while (( <> ) '\n') start in
          report start stop "unterminated text";
          check_utf8 (start + 1) stop;
          (None, stop))
    else
      match List.find_opt (symbol_at start) symbols with
      | Some symbol -> (Some (Token.Symbol symbol), start + String.length symbol)
      | None ->
          let decoded = decode start in
          if Uchar.utf_decode_is_valid decoded then (
            let stop = start + Uchar.utf_decode_length decoded in
            report start stop "unexpected character";
            (None, stop))
          else
            let stop = invalid_utf8_stop length start in
            report start stop "invalid UTF-8";
            (None, stop)
  in
  (* A line between two levels stays in the inner block, so that the parser
     reads it where it most likely belongs and reports nothing more. *)
  let misaligned at stop =
    match !indents with
    | (column, block_start, tabbed) :: (enclosing, _, enclosing_tabbed) :: _ ->
        errors :=
          {
            Diagnostic.span = { start = at; stop };
            message =
              Printf.sprintf
                "expected this line at column %d, like the rest of its block, \
                 or at column %d to close the block%s"
                (column + 1) (enclosing + 1)
                (tab_columns (tabbed || enclosing_tabbed));
            related =
              [
                {
                  path;
                  span = { start = block_start; stop = block_start };
                  message = "the block starts here";
                };
              ];
          }
          :: !errors
    | _ -> ()
  in
  let layout ~tabbed indent first_token at stop =
    let continues =
      Option.fold ~none:false ~some:continues_previous_line first_token
    in
    let rec close_blocks () =
      match !indents with
      | (column, _, _) :: ((enclosing, _, _) :: _ as rest)
        when indent < column && indent <= enclosing ->
          indents := rest;
          emit Token.Dedent at at;
          close_blocks ()
      | _ -> ()
    in
    if !tokens <> [] then
      if indent > indent_of () then (
        if not continues then (
          indents := (indent, at, tabbed) :: !indents;
          emit Token.Indent at at))
      else (
        close_blocks ();
        if indent < indent_of () && not tabbed then misaligned at stop;
        if not continues then emit Token.Newline at at)
  in
  let push (token, stop) start =
    Option.iter (fun token -> emit token start stop) token;
    stop
  in
  (* A run of blanks holding tabs is one mistake. Indentation with tabs is
     still read, a tab reaching the next multiple of 8 columns, so that the
     lines after it keep their blocks. *)
  let report_tabs index =
    let stop = skip_while is_blank index in
    report index stop "tabs are not allowed, indent with spaces";
    stop
  in
  let rec scan index =
    if index < length then
      match source.[index] with
      | ' ' | '\r' -> scan (index + 1)
      | '\n' ->
          if !bracket_depth = 0 then start_line (index + 1) else scan (index + 1)
      | '-' when peek (index + 1) = '-' ->
          let stop = skip_while (( <> ) '\n') index in
          comments := { Span.start = index; stop } :: !comments;
          check_utf8 index stop;
          scan stop
      | '\t' -> scan (report_tabs index)
      | _ -> scan (push (read_token index) index)
  and start_line line_start =
    let first = skip_while is_blank line_start in
    if first < length then
      match source.[first] with
      | '\n' -> start_line (first + 1)
      | '\r' -> scan first
      | '-' when peek (first + 1) = '-' -> scan first
      | _ ->
          let indentation = slice line_start first in
          let tabbed = String.contains indentation '\t' in
          if tabbed then
            ignore (report_tabs (String.index_from source line_start '\t'));
          let token, stop = read_token first in
          layout ~tabbed (width indentation) token first stop;
          scan (push (token, stop) first)
  in
  start_line 0;
  List.iter
    (fun (indent, _, _) -> if indent > 0 then emit Token.Dedent length length)
    !indents;
  emit Token.Eof length length;
  {
    tokens = List.rev !tokens;
    errors = List.rev !errors;
    comments = List.rev !comments;
  }
