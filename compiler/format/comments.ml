open Ast
open Doc

type state = {
  source : string;
  token_starts : int array;
  mutable comments : Span.t list;
  mutable last : int;
  mutable hoisted : Span.t list;
}

let slice state (span : Span.t) =
  String.sub state.source span.start (span.stop - span.start)

let comment_text state span = String.trim (slice state span)

let line_start state position =
  match String.rindex_from_opt state.source (position - 1) '\n' with
  | Some newline -> newline + 1
  | None -> 0

let column state position = position - line_start state position

let own_line state position =
  let start = line_start state position in
  String.for_all (( = ) ' ') (String.sub state.source start (position - start))

let newline_between state start stop =
  match String.index_from_opt state.source start '\n' with
  | Some newline -> newline < stop
  | None -> false

let blank_between state start stop =
  let rec scan index after_newline only_spaces =
    index < stop
    &&
    match state.source.[index] with
    | '\n' -> (after_newline && only_spaces) || scan (index + 1) true true
    | ' ' | '\r' -> scan (index + 1) after_newline only_spaces
    | _ -> scan (index + 1) after_newline false
  in
  scan start false false

let first_at_least array position =
  let rec search low high =
    if low >= high then low
    else
      let middle = (low + high) / 2 in
      if array.(middle) >= position then search low middle
      else search (middle + 1) high
  in
  search 0 (Array.length array)

let next_token_start state position =
  let index = first_at_least state.token_starts position in
  if index < Array.length state.token_starts then state.token_starts.(index)
  else String.length state.source

let take state keep =
  let rec split taken = function
    | comment :: rest when keep comment -> split (comment :: taken) rest
    | rest ->
        state.comments <- rest;
        List.rev taken
  in
  split [] state.comments

(* Comments before [stop] that the item being built cannot place itself, such
   as one inside the subject of a "when", go before that item. *)
let hoist state stop =
  state.hoisted <-
    state.hoisted @ take state (fun comment -> comment.start < stop)

(* Prints the items of a block, one per line, with the comments around them:

     -- leading: a comment before the item
     item  -- trailing: a comment after the item on its last line
     -- end: an own-line comment after the last item, indented like the items

   A comment inside an item that no nested item claims is printed as a leading
   comment of that item. *)
let sequence ?(final = false) state items =
  let docs = ref [] and first = ref true in
  let add doc = docs := doc :: !docs in
  let separate start =
    if not !first then (
      if blank_between state state.last start then add Blank;
      add Hard);
    first := false
  in
  let comment (span : Span.t) =
    separate span.start;
    add (Text (comment_text state span));
    state.last <- max state.last span.stop
  in
  List.iter
    (fun ((span : Span.t), build) ->
      List.iter comment (take state (fun comment -> comment.start < span.start));
      separate span.start;
      let outer = state.hoisted in
      state.hoisted <- [];
      let item = build () in
      hoist state span.stop;
      List.iter
        (fun inner ->
          add (Text (comment_text state inner));
          add Hard)
        state.hoisted;
      state.hoisted <- outer;
      add item;
      state.last <- max state.last span.stop;
      let next = next_token_start state span.stop in
      List.iter
        (fun (trailing : Span.t) ->
          add (Trailing ("  " ^ comment_text state trailing));
          state.last <- max state.last trailing.stop)
        (take state (fun comment ->
             comment.start < next
             && not (newline_between state span.stop comment.start))))
    items;
  (match items with
  | [] -> ()
  | (first_span, _) :: _ ->
      let item_column = column state first_span.start
      and next = next_token_start state state.last in
      List.iter comment
        (take state (fun comment ->
             final
             || comment.start < next
                && own_line state comment.start
                && column state comment.start >= item_column)));
  Cat (List.rev !docs)

(* Pairs each comment with the item it belongs to: the innermost declaration,
   statement, branch, equation, signature or field whose region holds it. An
   item's region runs from the end of the previous item of its block, or of the
   token before it for the first one, to its own end:

     f x =          [ f ...........................................)
       y = 1 -- a       [ y = 1)[ -- a ... z)
       z                                     [ ... )

   A formatted file must pair the same comments with the same items. *)
let attachments source (file : file) =
  let { Lexer.tokens; comments; _ } = Lexer.tokenize ~path:"" source in
  let stops =
    tokens
    |> List.filter_map (fun (_, (span : Span.t)) ->
        if span.stop > span.start then Some span.stop else None)
    |> Array.of_list
  in
  let previous_stop position =
    let index = first_at_least stops (position + 1) - 1 in
    if index < 0 then 0 else stops.(index)
  in
  let regions = ref [] and count = ref 0 in
  let items spans =
    ignore
      (List.fold_left
         (fun previous ((span : Span.t), children) ->
           let start =
             Option.value previous ~default:(previous_stop span.start)
           in
           regions := (!count, start, span.stop) :: !regions;
           incr count;
           children ();
           Some span.stop)
         None spans)
  in
  let rec expression (node : expression) =
    match node.value with
    | When (subject, branches) ->
        expression subject;
        items
          (List.map
             (fun ((pattern : pattern), (result : expression)) ->
               ( { Span.start = pattern.span.start; stop = result.span.stop },
                 fun () -> expression result ))
             branches)
    | Handler (_, equations) -> items (List.map equation equations)
    | Block statements -> items (List.map statement statements)
    | If (condition, then_branch, else_branch) ->
        List.iter expression [ condition; then_branch; else_branch ]
    | Lambda (_, result) | Access (result, _) | Try result | Not result ->
        expression result
    | Update (target, fields) ->
        expression target;
        List.iter (fun (_, value) -> expression value) fields
    | Binary (_, left, right) -> List.iter expression [ left; right ]
    | Application (callee, arguments) ->
        List.iter expression (callee :: arguments)
    | Tuple items -> List.iter expression items
    | List_literal (items, tail) ->
        List.iter expression (items @ Option.to_list tail)
    | Variable _ | Constructor _ | Int _ | Float _ | Text _ | Field_function _
    | Unit ->
        ()
  and statement (node : statement) =
    ( node.span,
      fun () ->
        match node.value with
        | With handlers -> List.iter expression handlers
        | Binding (_, value) | Expression value -> expression value
        | Local_equation equation -> expression equation.value.body )
  and equation (node : equation) =
    (node.span, fun () -> expression node.value.body)
  in
  let leaf (span : Span.t) = (span, ignore) in
  let signature (node : signature) = leaf node.span in
  let declaration (node : declaration) =
    ( node.span,
      fun () ->
        match node.value with
        | Type { definition = Fields fields; _ } ->
            items
              (List.map
                 (fun ((field : name), (type_ : type_)) ->
                   leaf
                     { Span.start = field.span.start; stop = type_.span.stop })
                 fields)
        | Type _ | Signature _ -> ()
        | Capability { operations; _ } -> items (List.map signature operations)
        | Class { methods; _ } ->
            items
              (List.concat_map
                 (fun (method_, defaults) ->
                   signature method_ :: List.map equation defaults)
                 methods)
        | Instance { equations; _ } -> items (List.map equation equations)
        | Equation node -> expression node.value.body
        | Test { body; _ } -> expression body )
  in
  items (List.map declaration file.declarations);
  let regions =
    List.sort
      (fun (index, start, _) (other, other_start, _) ->
        compare (start, index) (other_start, other))
      !regions
  in
  let rec sweep open_ regions comments paired =
    match (comments, regions) with
    | [], _ -> paired
    | (comment : Span.t) :: _, (index, start, stop) :: rest
      when start <= comment.start ->
        let open_ = List.filter (fun (_, stop) -> stop > start) open_ in
        sweep ((index, stop) :: open_) rest comments paired
    | comment :: rest, _ ->
        let open_ = List.filter (fun (_, stop) -> stop > comment.start) open_ in
        let owner = match open_ with (index, _) :: _ -> index | [] -> -1 in
        let text =
          String.trim
            (String.sub source comment.start (comment.stop - comment.start))
        in
        sweep open_ regions rest ((owner, text) :: paired)
  in
  List.sort compare (sweep [] regions comments [])
