open Ast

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

let block state items = Nest (Cat [ Hard; sequence state items ])
let dotted = String.concat "."

let joined separator = function
  | [] -> []
  | first :: rest ->
      first :: List.concat_map (fun doc -> [ Text separator; doc ]) rest

let comma_separated docs =
  match docs with
  | [] -> []
  | first :: rest ->
      first :: List.concat_map (fun doc -> [ Text ","; Line " "; doc ]) rest

let bracket opening closing = function
  | [] -> Text (opening ^ closing)
  | items ->
      Group
        (Cat
           [
             Text opening;
             Nest (Cat (Line "" :: comma_separated items));
             Line "";
             Text closing;
           ])

(* Text is printed from the source so escapes and interpolations stay as
   written. A parenthesized literal has the span of its parentheses. *)
let raw_text state (span : Span.t) =
  let source = state.source in
  let opening = String.index_from source span.start '"' in
  let rec closing index =
    match source.[index] with
    | '"' -> index
    | '\\' -> closing (index + 2)
    | _ -> closing (index + 1)
  in
  String.sub source opening (closing (opening + 1) - opening + 1)

let parenthesize_below min level text =
  if level < min then "(" ^ text ^ ")" else text

let rec type_text min (type_ : type_) =
  let text, level =
    match type_.value with
    | Type_name path -> (dotted path, 2)
    | Type_variable name -> (name, 2)
    | Unit_type -> ("()", 2)
    | Tuple_type types ->
        ("(" ^ String.concat ", " (List.map (type_text 0) types) ^ ")", 2)
    | Type_application (head, arguments) ->
        (String.concat " " (List.map (type_text 2) (head :: arguments)), 1)
    | Function_type (argument, result) ->
        (type_text 1 argument ^ " -> " ^ type_text 0 result, 0)
  in
  parenthesize_below min level text

let rec pattern_text state min (pattern : pattern) =
  let text, level =
    match pattern.value with
    | Wildcard -> ("_", 1)
    | Variable_pattern name | Int_pattern name -> (name, 1)
    | Text_pattern _ -> (raw_text state pattern.span, 1)
    | Unit_pattern -> ("()", 1)
    | Constructor_pattern (path, []) -> (dotted path.value, 1)
    | Constructor_pattern (path, arguments) ->
        ( String.concat " "
            (dotted path.value :: List.map (pattern_text state 1) arguments),
          0 )
    | Tuple_pattern patterns ->
        ( "("
          ^ String.concat ", " (List.map (pattern_text state 0) patterns)
          ^ ")",
          1 )
    | List_pattern patterns ->
        ( "["
          ^ String.concat ", " (List.map (pattern_text state 0) patterns)
          ^ "]",
          1 )
  in
  parenthesize_below min level text

let signature_text (signature : signature) =
  let { subject; context; signature_type } = signature.value in
  let context =
    match context with
    | [] -> ""
    | constraints ->
        String.concat ", " (List.map (type_text 1) constraints) ^ " => "
  in
  subject.value ^ " : " ^ context ^ type_text 0 signature_type

let operator_level = function
  | "|>" -> 2
  | "or" -> 3
  | "and" -> 4
  | "==" | "!=" | "<" | "<=" | ">" | ">=" -> 6
  | "++" -> 7
  | "+" | "-" -> 8
  | "*" | "/" | "%" -> 9
  | _ -> 10

let comparison_level = 6

let level (expression : expression) =
  match expression.value with
  | When _ | If _ | Lambda _ | Handler _ | Block _ -> 0
  | Update _ -> 1
  | Binary (operator, _, _) -> operator_level operator.value
  | Not _ -> 5
  | Try _ -> 11
  | Application _ -> 12
  | Access _ -> 13
  | Variable _ | Constructor _ | Int _ | Float _ | Text _ | Field_function _
  | Unit | Tuple _ | List_literal _ ->
      14

let rec has_block (expression : expression) =
  match expression.value with
  | When _ | Handler _ | Block _ -> true
  | If (condition, then_branch, else_branch) ->
      List.exists has_block [ condition; then_branch; else_branch ]
  | Lambda (_, result) -> has_block result
  | Update (_, fields) -> List.exists (fun (_, value) -> has_block value) fields
  | _ -> false

(* "r with a = s with b = 1, c = 2" gives c to the inner update, so a field
   value that ends in an update needs parentheses unless it is the last. *)
let rec ends_with_update (expression : expression) =
  match expression.value with
  | Update _ -> true
  | Lambda (_, result) | If (_, _, result) -> ends_with_update result
  | _ -> false

(* [Body] is a whole equation or branch body, [Statement] a whole statement
   in a block, which also starts its line. *)
type position = Inside | Body | Statement

let rec expression state ?(position = Inside) ~nested min
    (expression : expression) =
  if level expression < min then
    Cat [ Text "("; expression_doc state Inside true expression; Text ")" ]
  else expression_doc state position nested expression

and expression_doc state position nested (node : expression) =
  let sub min operand = expression state ~nested min operand in
  match node.value with
  | Variable text | Constructor text | Int text | Float text -> Text text
  | Text _ -> Text (raw_text state node.span)
  | Field_function name -> Text ("." ^ name)
  | Unit -> Text "()"
  | Tuple items ->
      bracket "(" ")" (List.map (expression state ~nested:true 0) items)
  | List_literal items ->
      bracket "[" "]" (List.map (expression state ~nested:true 0) items)
  | Access (target, member) -> Cat [ sub 13 target; Text ("." ^ member.value) ]
  | Application (callee, arguments) ->
      let callee = sub 13 callee in
      let arguments = List.map (sub 13) arguments in
      (* Outside brackets a line that starts with an argument would open a
         block, so only bracketed applications break between arguments. *)
      if nested then
        Group
          (Cat
             [
               callee;
               Nest
                 (Cat
                    (List.concat_map
                       (fun argument -> [ Line " "; argument ])
                       arguments));
             ])
      else Cat (joined " " (callee :: arguments))
  | Try operand -> Cat [ Text "try "; sub 12 operand ]
  | Not operand -> Cat [ Text "not "; sub (comparison_level + 1) operand ]
  | Binary (operator, _, _) -> chain state position nested node operator.value
  | Update (target, fields) ->
      let last = List.length fields - 1 in
      let field index ((name : name), value) =
        let min = if index < last && ends_with_update value then 2 else 0 in
        Cat [ Text (name.value ^ " = "); sub min value ]
      in
      let fields = List.mapi field fields in
      Group
        (Cat
           [
             sub 2 target;
             Text " with ";
             List.hd fields;
             Nest
               (Cat
                  (List.concat_map
                     (fun field -> [ Line ""; Text ", "; field ])
                     (List.tl fields)));
           ])
  | When (subject, branches) ->
      let subject_doc = sub 0 subject in
      hoist state subject.span.stop;
      let branches = block state (List.map (branch_item state) branches) in
      Cat [ Text "when "; subject_doc; Text " is"; branches ]
  | If (condition, then_branch, else_branch)
    when has_block then_branch || has_block else_branch ->
      let branch (body : expression) =
        match body.value with
        | Block statements ->
            block state (List.map (statement_item state) statements)
        | _ -> Cat [ Text " "; sub 0 body ]
      in
      let condition_doc = sub 0 condition in
      hoist state condition.span.stop;
      let then_doc = branch then_branch in
      hoist state then_branch.span.stop;
      let else_doc = branch else_branch in
      Cat
        [
          Text "if ";
          condition_doc;
          Text " then";
          then_doc;
          Hard;
          Text "else";
          else_doc;
        ]
  | If (condition, then_branch, else_branch) ->
      let condition = sub 0 condition in
      let then_branch = sub 0 then_branch in
      let head = Cat [ Text "if "; condition; Text " then "; then_branch ] in
      let else_part = Cat [ Text "else "; sub 0 else_branch ] in
      if position = Statement then Cat [ head; Hard; else_part ]
      else Group (Cat [ head; Nest (Cat [ Line " "; else_part ]) ])
  | Lambda (parameters, result) ->
      Cat
        [
          Text
            ("\\"
            ^ String.concat " " (List.map (pattern_text state 1) parameters)
            ^ " -> ");
          sub 0 result;
        ]
  | Handler (capability, equations) ->
      Cat
        [
          Text (dotted capability.value ^ " where");
          block state (List.map (equation_item state) equations);
        ]
  | Block statements -> block state (List.map (statement_item state) statements)

(* The operands of one precedence level, flattened: "a + b - c" is a chain of
   three. A broken chain puts each operator at the start of its own line. *)
and chain state position nested (node : expression) operator =
  let level = operator_level operator in
  let rec left (node : expression) operands =
    match node.value with
    | Binary (operator, first, second)
      when operator_level operator.value = level ->
        left first ((operator.value, second) :: operands)
    | _ -> ("", node) :: operands
  in
  let rec right (node : expression) =
    match node.value with
    | Binary ({ value = "++"; _ }, first, second) -> first :: right second
    | _ -> [ node ]
  in
  let operands =
    match node.value with
    | Binary (_, first, second) when level = comparison_level ->
        [ ("", first); (operator, second) ]
    | _ when operator = "++" ->
        List.mapi
          (fun index operand -> ((if index = 0 then "" else "++"), operand))
          (right node)
    | _ -> left node []
  in
  let docs =
    List.map
      (fun (operator, operand) ->
        (operator, expression state ~nested (level + 1) operand))
      operands
  in
  let stages = List.length docs - 1 in
  let forced = operator = "|>" && stages >= 2 && position <> Inside in
  let separator = if forced then Hard else Line " " in
  let tail =
    Nest
      (Cat
         (List.concat_map
            (fun (operator, doc) -> [ separator; Text (operator ^ " "); doc ])
            (List.tl docs)))
  in
  let whole = Cat [ snd (List.hd docs); tail ] in
  if forced then whole else Group whole

and body state (node : expression) =
  match node.value with
  | Block statements -> block state (List.map (statement_item state) statements)
  | _ -> Cat [ Text " "; expression state ~position:Body ~nested:false 0 node ]

and statement_item state (statement : statement) =
  (statement.span, fun () -> statement_doc state statement)

and statement_doc state (statement : statement) =
  match statement.value with
  | With handlers ->
      (* After a handler's block the comma must start a new line. *)
      let separator (previous : expression) =
        if has_block previous then [ Hard; Text ", " ] else [ Text ", " ]
      in
      let rec docs previous = function
        | [] -> []
        | handler :: rest ->
            let doc = expression state ~nested:false 0 handler in
            separator previous @ (doc :: docs handler rest)
      in
      let first = List.hd handlers in
      let first_doc = expression state ~nested:false 0 first in
      Cat (Text "with " :: first_doc :: docs first (List.tl handlers))
  | Binding (pattern, value) ->
      Cat [ Text (pattern_text state 0 pattern ^ " ="); body state value ]
  | Local_equation equation -> equation_doc state equation
  | Expression node -> expression state ~position:Statement ~nested:false 0 node

and branch_item state ((pattern : pattern), (result : expression)) =
  ( { Span.start = pattern.span.start; stop = result.span.stop },
    fun () ->
      Cat [ Text (pattern_text state 0 pattern ^ " ->"); body state result ] )

and equation_item state (equation : equation) =
  (equation.span, fun () -> equation_doc state equation)

and equation_doc state (equation : equation) =
  let { name; parameters; body = result } = equation.value in
  Cat
    [
      Text
        (String.concat " "
           (name.value :: List.map (pattern_text state 1) parameters)
        ^ " =");
      body state result;
    ]

let signature_item (signature : signature) =
  (signature.span, fun () -> Text (signature_text signature))

let type_doc state name parameters definition =
  let head =
    "type "
    ^ String.concat " "
        (List.map (fun (name : name) -> name.value) (name :: parameters))
  in
  match definition with
  | Primitive -> Text head
  | Fields fields ->
      let field ((field : name), (type_ : type_)) =
        ( { Span.start = field.span.start; stop = type_.span.stop },
          fun () -> Text (field.value ^ " : " ^ type_text 0 type_) )
      in
      Cat [ Text (head ^ " ="); block state (List.map field fields) ]
  | Variants variants ->
      let variant ((name : name), arguments) =
        String.concat " " (name.value :: List.map (type_text 2) arguments)
      in
      let one_line =
        head ^ " = " ^ String.concat " | " (List.map variant variants)
      in
      if
        List.for_all (fun (_, arguments) -> arguments = []) variants
        && display_length one_line <= width
      then Text one_line
      else
        let item index (((name : name), arguments) as variant_) =
          let stop =
            List.fold_left
              (fun _ (type_ : type_) -> type_.span.stop)
              name.span.stop arguments
          in
          ( { Span.start = name.span.start; stop },
            fun () ->
              Text ((if index = 0 then "= " else "| ") ^ variant variant_) )
        in
        Cat [ Text head; block state (List.mapi item variants) ]

let declaration_doc state (declaration : declaration) =
  match declaration.value with
  | Type { name; parameters; definition } ->
      type_doc state name parameters definition
  | Capability { name; operations } ->
      Cat
        [
          Text ("capability " ^ name.value);
          block state (List.map signature_item operations);
        ]
  | Class { name; parameter; methods } ->
      Cat
        [
          Text ("class " ^ name.value ^ " " ^ parameter.value);
          block state
            (List.concat_map
               (fun (signature, defaults) ->
                 signature_item signature
                 :: List.map (equation_item state) defaults)
               methods);
        ]
  | Instance { class_name; instance_type; equations } -> (
      let head =
        Text
          ("instance " ^ dotted class_name.value ^ " "
         ^ type_text 2 instance_type)
      in
      match equations with
      | [] -> head
      | _ ->
          Cat [ head; block state (List.map (equation_item state) equations) ])
  | Signature signature -> Text (signature_text signature)
  | Equation equation -> equation_doc state equation
  | Test { description; body = result } ->
      Cat
        [
          Text ("test " ^ raw_text state description.span ^ " =");
          body state result;
        ]

let import_stop { module_name; alias } =
  match alias with
  | Some alias -> alias.span.stop
  | None -> module_name.span.stop

(* Imports that share a source line share a "use" line. *)
let use_items state imports =
  let groups =
    List.fold_left
      (fun groups import ->
        match groups with
        | (previous :: _ as group) :: rest
          when not
                 (newline_between state (import_stop previous)
                    import.module_name.span.start) ->
            (import :: group) :: rest
        | _ -> [ import ] :: groups)
      [] imports
  in
  List.rev_map
    (fun reversed ->
      let group = List.rev reversed in
      let import_text { module_name; alias } =
        dotted module_name.value
        ^ Option.fold ~none:""
            ~some:(fun (alias : name) -> " as " ^ alias.value)
            alias
      in
      ( {
          Span.start = (List.hd group).module_name.span.start;
          stop = import_stop (List.hd reversed);
        },
        fun () -> Text ("use " ^ String.concat ", " (List.map import_text group))
      ))
    groups

let comments source =
  let { Lexer.comments; _ } = Lexer.tokenize source in
  List.map
    (fun (span : Span.t) ->
      String.trim (String.sub source span.start (span.stop - span.start)))
    comments

let print source (file : file) =
  let { Lexer.tokens; comments; _ } = Lexer.tokenize source in
  let state =
    {
      source;
      token_starts =
        Array.of_list (List.map (fun (_, (span : Span.t)) -> span.start) tokens);
      comments;
      last = 0;
      hoisted = [];
    }
  in
  let declaration_item (declaration : declaration) =
    (declaration.span, fun () -> declaration_doc state declaration)
  in
  render
    (sequence ~final:true state
       (use_items state file.imports
       @ List.map declaration_item file.declarations))

(* Pairs each comment with the item it belongs to: the innermost declaration,
   statement, branch, equation, signature or field whose region holds it. An
   item's region runs from the end of the previous item of its block, or of the
   token before it for the first one, to its own end:

     f x =          [ f ...........................................)
       y = 1 -- a       [ y = 1)[ -- a ... z)
       z                                     [ ... )

   A formatted file must pair the same comments with the same items. *)
let attachments source (file : file) =
  let { Lexer.tokens; comments; _ } = Lexer.tokenize source in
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
    | Tuple items | List_literal items -> List.iter expression items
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

(* The output must parse to the same tree and keep every comment with its
   item. A failure
   here is a formatter bug, so the file is refused instead of changed. *)
let format source =
  match Parser.parse source with
  | _, (_ :: _ as errors) -> Error errors
  | file, [] ->
      let output = print source file in
      let reparsed, errors = Parser.parse output in
      if
        errors = []
        && Ast.show reparsed = Ast.show file
        && attachments output reparsed = attachments source file
      then Ok output
      else
        Error
          [
            ( { Span.start = 0; stop = 0 },
              "voxi fmt would change the meaning or the comments of this file, \
               which is a bug in the formatter" );
          ]
