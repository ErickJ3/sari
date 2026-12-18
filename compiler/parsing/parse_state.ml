open Ast

exception Syntax_error

type state = {
  tokens : (Token.t * Span.t) array;
  mutable position : int;
  mutable last_stop : int;
  errors : Diagnostic.t list ref;
  wildcards : Span.t list ref;
  end_of_input : string;
  path : string;
  source : string;
  quiet_lines : Span.t list ref;
}

let peek state = fst state.tokens.(state.position)

let token_at state offset =
  state.tokens.(min (state.position + offset) (Array.length state.tokens - 1))

let peek_at state offset = fst (token_at state offset)
let current_span state = snd state.tokens.(state.position)
let start state = (current_span state).start

let advance state =
  let token, span = state.tokens.(state.position) in
  match token with
  | Token.Eof -> ()
  | Newline | Indent | Dedent -> state.position <- state.position + 1
  | _ ->
      state.last_stop <- span.stop;
      state.position <- state.position + 1

let finish state start value =
  { value; span = { Span.start; stop = max start state.last_stop } }

let join (first : Span.t) (last : Span.t) =
  { Span.start = first.start; stop = last.stop }

let report state span message =
  state.errors := Diagnostic.make span message :: !(state.errors)

(* The layout column, counted from 1, of the line holding [offset], and
   whether tabs indent it. *)
let indentation state offset =
  let line_start =
    match String.rindex_from_opt state.source (offset - 1) '\n' with
    | Some newline -> newline + 1
    | None -> 0
  in
  let rec first index =
    if
      index < offset
      && (state.source.[index] = ' ' || state.source.[index] = '\t')
    then first (index + 1)
    else index
  in
  let blanks =
    String.sub state.source line_start (first line_start - line_start)
  in
  (Lexer.width blanks + 1, String.contains blanks '\t')

let describe state = function
  | Token.Newline -> "end of line"
  | Indent -> "an indented block"
  | Dedent -> "end of block"
  | Eof -> state.end_of_input
  | Text _ -> "text"
  | Lower text | Upper text | Int text | Float text | Keyword text | Symbol text
    ->
      "'" ^ text ^ "'"

(* A layout token sits at the start of the next line, so an error about it
   points just after the last real token instead. *)
let error_span state =
  match peek state with
  | (Newline | Dedent | Eof) when state.position > 0 ->
      { Span.start = state.last_stop; stop = state.last_stop }
  | _ -> current_span state

let fail state message =
  report state (error_span state) message;
  raise Syntax_error

let fail_expected state what =
  fail state
    (Printf.sprintf "expected %s, found %s" what (describe state (peek state)))

let expect state token what =
  if peek state = token then advance state else fail_expected state what

let lower state what =
  match peek state with
  | Token.Lower "_" -> fail state "'_' can only be a pattern"
  | Token.Lower text ->
      let span = current_span state in
      advance state;
      { value = text; span }
  | _ -> fail_expected state what

let upper state what =
  match peek state with
  | Token.Upper text ->
      let span = current_span state in
      advance state;
      { value = text; span }
  | _ -> fail_expected state what

let touches_previous state offset =
  let index = state.position + offset in
  index > 0
  && (snd state.tokens.(index)).start = (snd state.tokens.(index - 1)).stop

let path state what =
  let start = start state in
  let first = (upper state what).value in
  let rec more names =
    match (peek state, peek_at state 1) with
    | Token.Symbol ".", Token.Upper name when touches_previous state 0 ->
        advance state;
        advance state;
        more (name :: names)
    | _ -> List.rev names
  in
  let names = more [ first ] in
  finish state start names

let synchronize state =
  let rec skip depth =
    match peek state with
    | Token.Eof -> ()
    | (Newline | Dedent) when depth = 0 -> ()
    | Indent ->
        advance state;
        skip (depth + 1)
    | Dedent ->
        advance state;
        skip (depth - 1)
    | _ ->
        advance state;
        skip depth
  in
  skip 0

let attempt state item =
  let wildcards = !(state.wildcards) in
  try Some (item state)
  with Syntax_error ->
    state.wildcards := wildcards;
    synchronize state;
    None

(* The lexer opens a block on any deeper line; only here is it known that
   nothing asked for one. *)
let unexpected_block state ~closing ~block_start =
  let line = snd (token_at state 1) in
  let expected, tabbed = indentation state block_start in
  let note =
    if closing = Token.Dedent then
      [
        {
          Diagnostic.path = state.path;
          span = { start = block_start; stop = block_start };
          message = "the block starts here";
        };
      ]
    else []
  in
  state.errors :=
    {
      Diagnostic.span = line;
      message =
        Printf.sprintf
          "this line is indented deeper than the line before but nothing opens \
           a block there; expected it at column %d, like the rest of the %s%s"
          expected
          (if closing = Token.Dedent then "block" else "file")
          (Lexer.tab_columns tabbed);
      related = note;
    }
    :: !(state.errors)

let sequence state item ~closing =
  let block_start = start state in
  let rec next items =
    match peek state with
    | Token.Newline ->
        advance state;
        parse_item items
    | token when token = closing || token = Eof -> List.rev items
    | Indent ->
        unexpected_block state ~closing ~block_start;
        synchronize state;
        next items
    | token ->
        report state (error_span state)
          ("expected end of line, found " ^ describe state token);
        if token = Dedent then advance state else synchronize state;
        next items
  and parse_item items =
    next (match attempt state item with Some x -> x :: items | None -> items)
  in
  parse_item []

let is_layout = function
  | Token.Newline | Indent | Dedent | Eof -> true
  | _ -> false

(* The next line is not deeper than the one that needs a block. Whatever goes
   wrong on that line is most likely the same mistake, so it is not reported. *)
let fail_shallow_block state what =
  let rec index_from at accepts =
    if
      at < Array.length state.tokens - 1
      && not (accepts (fst state.tokens.(at)))
    then index_from (at + 1) accepts
    else at
  in
  let first = index_from state.position (fun token -> not (is_layout token)) in
  let stop = index_from first is_layout in
  state.quiet_lines :=
    {
      Span.start = (snd state.tokens.(first)).start;
      stop = (snd state.tokens.(stop)).start;
    }
    :: !(state.quiet_lines);
  let column, tabbed = indentation state state.last_stop in
  fail state
    (Printf.sprintf "%s on the next line, deeper than column %d%s" what column
       (Lexer.tab_columns tabbed))

let block state item =
  (match peek state with
  | Token.Newline | Dedent ->
      fail_shallow_block state "expected an indented block"
  | _ -> expect state Token.Indent "an indented block");
  let items = sequence state item ~closing:Token.Dedent in
  expect state Token.Dedent "end of block";
  items

let separated state item separator =
  let rec more items =
    if peek state = Token.Symbol separator then (
      advance state;
      more (item state :: items))
    else List.rev items
  in
  more [ item state ]

let parenthesized state item ~unit ~tuple =
  let start = start state in
  advance state;
  if peek state = Token.Symbol ")" then (
    advance state;
    finish state start unit)
  else
    let items = separated state item "," in
    expect state (Token.Symbol ")") "')'";
    match items with
    | [ single ] -> { single with span = (finish state start ()).span }
    | items -> finish state start (tuple items)

let bracketed state item =
  advance state;
  if peek state = Token.Symbol "]" then (
    advance state;
    ([], None))
  else
    let items = separated state item "," in
    let tail =
      if peek state = Token.Symbol "|" then (
        advance state;
        Some (item state))
      else None
    in
    expect state (Token.Symbol "]") "']'";
    (items, tail)
