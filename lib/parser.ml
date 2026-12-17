open Ast

exception Syntax_error

type state = {
  tokens : (Token.t * Span.t) array;
  mutable position : int;
  mutable last_stop : int;
  errors : (Span.t * string) list ref;
  wildcards : Span.t list ref;
  end_of_input : string;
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
  state.errors := (span, message) :: !(state.errors)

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

let sequence state item ~closing =
  let rec next items =
    match peek state with
    | Token.Newline ->
        advance state;
        parse_item items
    | token when token = closing || token = Eof -> List.rev items
    | token ->
        report state (error_span state)
          ("expected end of line, found " ^ describe state token);
        if token = Dedent then advance state else synchronize state;
        next items
  and parse_item items =
    next (match attempt state item with Some x -> x :: items | None -> items)
  in
  parse_item []

let block state item =
  expect state Token.Indent "an indented block";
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
    [])
  else
    let items = separated state item "," in
    expect state (Token.Symbol "]") "']'";
    items

let starts_type_atom state =
  match peek state with
  | Token.Upper _ | Lower _ | Symbol "(" -> true
  | _ -> false

let rec type_ state = function_tail state (type_application state)

and function_tail state argument =
  if peek state = Token.Symbol "->" then (
    advance state;
    let result = type_ state in
    {
      value = Function_type (argument, result);
      span = join argument.span result.span;
    })
  else argument

and type_application state =
  match peek state with
  | Token.Upper _ | Lower _ ->
      let start = start state in
      let head = type_atom state in
      let arguments = type_atoms state in
      if arguments = [] then head
      else finish state start (Type_application (head, arguments))
  | _ -> type_atom state

and type_atoms state =
  if starts_type_atom state then
    let atom = type_atom state in
    atom :: type_atoms state
  else []

and type_atom state =
  match peek state with
  | Token.Upper _ ->
      let path = path state "a type" in
      { value = Type_name path.value; span = path.span }
  | Lower name ->
      let span = current_span state in
      advance state;
      { value = Type_variable name; span }
  | Symbol "(" ->
      parenthesized state type_ ~unit:Unit_type ~tuple:(fun types ->
          Tuple_type types)
  | _ -> fail_expected state "a type"

let signature state =
  let start = start state in
  let subject = lower state "a name" in
  expect state (Token.Symbol ":") "':'";
  let constraint_ state =
    match peek state with
    | Token.Upper _ -> type_application state
    | _ -> fail_expected state "a constraint"
  in
  let context, signature_type =
    match peek state with
    | Token.Upper _ -> (
        let constraints = separated state constraint_ "," in
        match (peek state, constraints) with
        | Symbol "=>", _ ->
            advance state;
            (constraints, type_ state)
        | _, [ argument ] -> ([], function_tail state argument)
        | _ -> fail_expected state "'=>' after the context")
    | _ -> ([], type_ state)
  in
  finish state start { subject; context; signature_type }

let escaped = function
  | '"' -> Some '"'
  | '\\' -> Some '\\'
  | 'n' -> Some '\n'
  | 't' -> Some '\t'
  | '{' -> Some '{'
  | _ -> None

let starts_atom state =
  match peek state with
  | Token.Lower _ | Upper _ | Int _ | Float _ | Text _ | Symbol ("(" | "[" | ".")
    ->
      true
  | _ -> false

let starts_pattern_atom state =
  match peek state with
  | Token.Lower _ | Upper _ | Int _ | Text _ | Symbol ("(" | "[") -> true
  | _ -> false

let handler_ahead state =
  let rec after_name offset =
    match (peek_at state (offset + 1), peek_at state (offset + 2)) with
    | Token.Symbol ".", Token.Upper _ when touches_previous state (offset + 1)
      ->
        after_name (offset + 2)
    | Keyword "where", _ -> true
    | _ -> false
  in
  match peek state with Token.Upper _ -> after_name 0 | _ -> false

let binary_operator state operators =
  match peek state with
  | (Token.Symbol operator | Keyword operator) when List.mem operator operators
    ->
      let span = current_span state in
      advance state;
      Some { value = operator; span }
  | _ -> None

let binary operator left right =
  { value = Binary (operator, left, right); span = join left.span right.span }

let left_associative state operators operand =
  let rec more left =
    match binary_operator state operators with
    | Some operator -> more (binary operator left (operand state))
    | None -> left
  in
  more (operand state)

let comparisons = [ "=="; "!="; "<"; "<="; ">"; ">=" ]

let not_a_pattern state (expression : expression) =
  report state expression.span "this expression is not a pattern";
  raise Syntax_error

(* Text content arrives raw from the lexer. Escapes become characters and each
   "{...}" is lexed and parsed on its own, with spans shifted back into the
   file. *)
let rec text_parts state raw (span : Span.t) =
  let base = span.start + 1 and length = String.length raw in
  let parts = ref [] and literal = Buffer.create 16 and literal_start = ref 0 in
  let add_literal index character =
    if Buffer.length literal = 0 then literal_start := base + index;
    Buffer.add_char literal character
  in
  let flush stop =
    if Buffer.length literal > 0 then (
      parts :=
        Literal
          {
            value = Buffer.contents literal;
            span = { start = !literal_start; stop };
          }
        :: !parts;
      Buffer.clear literal)
  in
  let rec scan index =
    if index >= length then flush (base + length)
    else
      match raw.[index] with
      | '\\' when index + 1 < length ->
          (match escaped raw.[index + 1] with
          | Some character -> add_literal index character
          | None ->
              report state
                { start = base + index; stop = base + index + 2 }
                (Printf.sprintf "unknown escape '\\%c'" raw.[index + 1]));
          scan (index + 2)
      | '{' -> (
          flush (base + index);
          match String.index_from_opt raw (index + 1) '}' with
          | None ->
              report state
                { start = base + index; stop = base + length }
                "interpolation is missing its closing '}'"
          | Some closing ->
              let source = String.sub raw (index + 1) (closing - index - 1) in
              Option.iter
                (fun expression -> parts := Interpolation expression :: !parts)
                (interpolation state source (base + index + 1));
              scan (closing + 1))
      | character ->
          add_literal index character;
          scan (index + 1)
  in
  scan 0;
  List.rev !parts

and interpolation state source offset =
  match String.index_opt source '"' with
  | Some quote ->
      report state
        { start = offset + quote; stop = offset + quote + 1 }
        "an interpolated expression cannot contain text";
      None
  | None -> (
      let { Lexer.tokens; errors; _ } = Lexer.tokenize source in
      let shift (span : Span.t) =
        { Span.start = span.start + offset; stop = span.stop + offset }
      in
      List.iter
        (fun (span, message) -> report state (shift span) message)
        errors;
      let inner =
        {
          tokens =
            Array.of_list
              (List.map (fun (token, span) -> (token, shift span)) tokens);
          position = 0;
          last_stop = offset;
          errors = state.errors;
          wildcards = state.wildcards;
          end_of_input = "'}'";
        }
      in
      let wildcards = !(state.wildcards) in
      try
        let expression = expression inner in
        if peek inner <> Token.Eof then fail_expected inner "'}'";
        Some expression
      with Syntax_error ->
        state.wildcards := wildcards;
        None)

and plain_text state raw span message =
  text_parts state raw span
  |> List.map (function
    | Literal literal -> literal.value
    | Interpolation (expression : expression) ->
        report state expression.span message;
        "")
  |> String.concat ""

and pattern state =
  match peek state with
  | Token.Upper _ ->
      let start = start state in
      let constructor = path state "a constructor" in
      let arguments = pattern_atoms state in
      finish state start (Constructor_pattern (constructor, arguments))
  | _ -> pattern_atom state

and pattern_atoms state =
  if starts_pattern_atom state then
    let atom = pattern_atom state in
    atom :: pattern_atoms state
  else []

and pattern_atom state =
  let span = current_span state in
  match peek state with
  | Token.Lower name ->
      advance state;
      { value = (if name = "_" then Wildcard else Variable_pattern name); span }
  | Upper _ ->
      let constructor = path state "a constructor" in
      { value = Constructor_pattern (constructor, []); span = constructor.span }
  | Int digits ->
      advance state;
      { value = Int_pattern digits; span }
  | Text raw ->
      advance state;
      {
        value =
          Text_pattern
            (plain_text state raw span "a text pattern cannot interpolate");
        span;
      }
  | Symbol "(" ->
      parenthesized state pattern ~unit:Unit_pattern ~tuple:(fun patterns ->
          Tuple_pattern patterns)
  | Symbol "[" ->
      let start = start state in
      let patterns = bracketed state pattern in
      finish state start (List_pattern patterns)
  | _ -> fail_expected state "a pattern"

and equation state =
  let start = start state in
  let name = lower state "a name" in
  let parameters = pattern_atoms state in
  expect state (Token.Symbol "=") "'='";
  let body = body state in
  finish state start { name; parameters; body }

and body state =
  if peek state = Token.Indent then (
    let start = start state and last_dropped = ref false in
    let statements =
      block state (fun state ->
          last_dropped := true;
          let statement = statement state in
          last_dropped := false;
          statement)
    in
    (match List.rev statements with
    | ({ value = With _ | Binding _ | Local_equation _; _ } as last) :: _
      when not !last_dropped ->
        report state last.span "a block must end with an expression"
    | _ -> ());
    finish state start (Block statements))
  else expression state

and statement state =
  let start = start state in
  match peek state with
  | Token.Keyword "with" ->
      advance state;
      let handlers = separated state expression "," in
      finish state start (With handlers)
  | _ ->
      let wildcards = !(state.wildcards) in
      let expression = expression state in
      if peek state <> Token.Symbol "=" then
        finish state start (Expression expression)
      else (
        state.wildcards := wildcards;
        advance state;
        let value = body state in
        match expression.value with
        | Application ({ value = Variable "_"; span }, _) ->
            report state span "'_' can only be a pattern";
            raise Syntax_error
        | Application ({ value = Variable name; span }, arguments) ->
            let parameters = List.map (as_pattern state) arguments in
            let equation =
              finish state start
                { name = { value = name; span }; parameters; body = value }
            in
            finish state start (Local_equation equation)
        | _ -> finish state start (Binding (as_pattern state expression, value)))

and as_pattern state (expression : expression) =
  let pattern value = { value; span = expression.span } in
  match expression.value with
  | Variable "_" -> pattern Wildcard
  | Variable name -> pattern (Variable_pattern name)
  | Constructor _ | Access _ ->
      pattern (Constructor_pattern (as_path state expression, []))
  | Application (constructor, arguments) ->
      pattern
        (Constructor_pattern
           (as_path state constructor, List.map (as_pattern state) arguments))
  | Int digits -> pattern (Int_pattern digits)
  | Text parts ->
      let text =
        List.map
          (function
            | Literal literal -> literal.value
            | Interpolation (expression : expression) ->
                report state expression.span "a text pattern cannot interpolate";
                "")
          parts
      in
      pattern (Text_pattern (String.concat "" text))
  | Unit -> pattern Unit_pattern
  | Tuple items -> pattern (Tuple_pattern (List.map (as_pattern state) items))
  | List_literal items ->
      pattern (List_pattern (List.map (as_pattern state) items))
  | _ -> not_a_pattern state expression

and as_path state (expression : expression) =
  let rec names (expression : expression) =
    match expression.value with
    | Constructor name -> [ name ]
    | Access (target, { value = member; _ }) when Lexer.is_upper member.[0] ->
        names target @ [ member ]
    | _ -> not_a_pattern state expression
  in
  { value = names expression; span = expression.span }

and expression state =
  match peek state with
  | Token.Keyword "when" -> when_ state
  | Keyword "if" -> if_ state
  | Symbol "\\" -> lambda state
  | _ when handler_ahead state -> handler state
  | _ -> update state

and when_ state =
  let start = start state in
  advance state;
  let subject = expression state in
  expect state (Token.Keyword "is") "'is'";
  let branch state =
    let pattern = pattern state in
    expect state (Token.Symbol "->") "'->'";
    (pattern, body state)
  in
  let branches = block state branch in
  finish state start (When (subject, branches))

and if_ state =
  let start = start state in
  advance state;
  let condition = expression state in
  expect state (Token.Keyword "then") "'then'";
  let then_branch = body state in
  expect state (Token.Keyword "else") "'else'";
  let else_branch = body state in
  finish state start (If (condition, then_branch, else_branch))

and lambda state =
  let start = start state in
  advance state;
  let parameters = pattern_atoms state in
  if parameters = [] then fail_expected state "a pattern";
  expect state (Token.Symbol "->") "'->'";
  let result = expression state in
  finish state start (Lambda (parameters, result))

and handler state =
  let start = start state in
  let capability = path state "a capability" in
  expect state (Token.Keyword "where") "'where'";
  let equations = block state equation in
  finish state start (Handler (capability, equations))

and update state =
  let start = start state in
  let target = pipeline state in
  if peek state <> Token.Keyword "with" then target
  else (
    advance state;
    let field_update state =
      let field = lower state "a field name" in
      expect state (Token.Symbol "=") "'='";
      (field, expression state)
    in
    (* A comma continues the updates only before "name =", so the innermost
       update takes it and "(r with a = 1, b)" stays a tuple. *)
    let rec more updates =
      match (peek state, peek_at state 1, peek_at state 2) with
      | Token.Symbol ",", Token.Lower _, Token.Symbol "=" ->
          advance state;
          more (field_update state :: updates)
      | _ -> List.rev updates
    in
    let updates = more [ field_update state ] in
    finish state start (Update (target, updates)))

and pipeline state =
  left_associative state [ "|>" ] (fun state ->
      left_associative state [ "or" ] (fun state ->
          left_associative state [ "and" ] negation))

and negation state =
  match peek state with
  | Token.Keyword "not" ->
      let start = start state in
      advance state;
      let operand = comparison state in
      finish state start (Not operand)
  | _ -> comparison state

and comparison state =
  let left = concatenation state in
  match binary_operator state comparisons with
  | None -> left
  | Some operator -> (
      let result = binary operator left (concatenation state) in
      match binary_operator state comparisons with
      | Some operator ->
          report state operator.span "comparisons do not chain";
          raise Syntax_error
      | None -> result)

and concatenation state =
  let left = sum state in
  match binary_operator state [ "++" ] with
  | Some operator -> binary operator left (concatenation state)
  | None -> left

and sum state =
  left_associative state [ "+"; "-" ] (fun state ->
      left_associative state [ "*"; "/"; "%" ] (fun state ->
          left_associative state [ ">>"; "<<" ] application))

and application state =
  match peek state with
  | Token.Keyword "try" ->
      let start = start state in
      advance state;
      let operand = plain_application state in
      finish state start (Try operand)
  | _ -> plain_application state

and plain_application state =
  let start = start state in
  let callee = access state in
  let rec arguments () =
    if starts_atom state then
      let argument = access state in
      argument :: arguments ()
    else []
  in
  match arguments () with
  | [] -> callee
  | arguments -> finish state start (Application (callee, arguments))

and access state =
  let start = start state in
  let rec more target =
    if peek state = Token.Symbol "." && touches_previous state 0 then (
      advance state;
      match peek state with
      | Token.Lower member | Upper member ->
          let span = current_span state in
          advance state;
          more (finish state start (Access (target, { value = member; span })))
      | _ -> fail_expected state "a field or member name after '.'")
    else target
  in
  more (atom state)

and atom state =
  let span = current_span state in
  let leaf value =
    advance state;
    { value; span }
  in
  match peek state with
  | Token.Lower name ->
      if name = "_" then state.wildcards := span :: !(state.wildcards);
      leaf (Variable name)
  | Upper name -> leaf (Constructor name)
  | Int digits -> leaf (Int digits)
  | Float digits -> leaf (Float digits)
  | Text raw ->
      advance state;
      { value = Text (text_parts state raw span); span }
  | Symbol "." ->
      let start = start state in
      advance state;
      let field = lower state "a field name after '.'" in
      finish state start (Field_function field.value)
  | Symbol "(" ->
      parenthesized state expression ~unit:Unit ~tuple:(fun items ->
          Tuple items)
  | Symbol "[" ->
      let start = start state in
      let items = bracketed state expression in
      finish state start (List_literal items)
  | Symbol "-" -> fail state "there is no unary minus, write 0 - x"
  | _ -> fail_expected state "an expression"

let type_declaration state start =
  advance state;
  let name = upper state "a type name" in
  let rec parameters () =
    match peek state with
    | Token.Lower _ ->
        let parameter = lower state "a type parameter" in
        parameter :: parameters ()
    | _ -> []
  in
  let parameters = parameters () in
  let primitive = peek state <> Token.Symbol "=" in
  if not primitive then advance state;
  let definition =
    if primitive then Primitive
    else if peek state = Token.Indent then
      Fields
        (block state (fun state ->
             let field = lower state "a field name" in
             expect state (Token.Symbol ":") "':'";
             (field, type_ state)))
    else
      Variants
        (separated state
           (fun state ->
             let variant = upper state "a variant" in
             (variant, type_atoms state))
           "|")
  in
  finish state start (Type { name; parameters; definition })

type class_item = Method of signature | Default of equation

let class_declaration state start =
  advance state;
  let name = upper state "a class name" in
  let parameter = lower state "a type parameter" in
  let items =
    block state (fun state ->
        if peek_at state 1 = Token.Symbol ":" then Method (signature state)
        else Default (equation state))
  in
  let methods =
    List.fold_left
      (fun methods item ->
        match (item, methods) with
        | Method signature, _ -> (signature, []) :: methods
        | Default equation, (signature, defaults) :: rest ->
            (signature, equation :: defaults) :: rest
        | Default equation, [] ->
            report state equation.span
              "an equation in a class must follow a signature";
            [])
      [] items
    |> List.rev_map (fun (signature, defaults) ->
        (signature, List.rev defaults))
  in
  finish state start (Class { name; parameter; methods })

let declaration state =
  let start = start state in
  match peek state with
  | Token.Keyword "type" -> type_declaration state start
  | Keyword "capability" ->
      advance state;
      let name = upper state "a capability name" in
      let operations = block state signature in
      finish state start (Capability { name; operations })
  | Keyword "class" -> class_declaration state start
  | Keyword "instance" ->
      advance state;
      let class_name = path state "a class name" in
      let instance_type = type_atom state in
      let equations =
        if peek state = Token.Indent then block state equation else []
      in
      finish state start (Instance { class_name; instance_type; equations })
  | Keyword "test" -> (
      advance state;
      match peek state with
      | Token.Text raw ->
          let span = current_span state in
          advance state;
          let description =
            plain_text state raw span "a test name cannot interpolate"
          in
          expect state (Token.Symbol "=") "'='";
          let body = body state in
          finish state start
            (Test { description = { value = description; span }; body })
      | _ -> fail_expected state "a test name")
  | Lower _ when peek_at state 1 = Token.Symbol ":" ->
      let signature = signature state in
      { value = Signature signature; span = signature.span }
  | Lower _ ->
      let equation = equation state in
      { value = Equation equation; span = equation.span }
  | _ -> fail_expected state "a declaration"

let import state =
  let module_name = path state "a module name" in
  let alias =
    if peek state = Token.Keyword "as" then (
      advance state;
      Some (upper state "a module alias"))
    else None
  in
  { module_name; alias }

type top_item = Use of import list | Declaration of declaration

let file state =
  let declared = ref false in
  let top_item state =
    match peek state with
    | Token.Keyword "use" ->
        let start = start state in
        advance state;
        let imports = separated state import "," in
        if !declared then (
          report state (finish state start ()).span
            "a use must come before every declaration";
          raise Syntax_error);
        Use imports
    | _ ->
        declared := true;
        Declaration (declaration state)
  in
  let items =
    if peek state = Token.Eof then []
    else sequence state top_item ~closing:Token.Eof
  in
  let imports, declarations =
    List.fold_left
      (fun (imports, declarations) -> function
        | Use uses -> (List.rev_append uses imports, declarations)
        | Declaration declaration -> (imports, declaration :: declarations))
      ([], []) items
  in
  if declarations = [] && !(state.errors) = [] then
    report state (current_span state)
      "expected a declaration, found end of file";
  { imports = List.rev imports; declarations = List.rev declarations }

let parse source =
  let { Lexer.tokens; errors = lexical_errors; _ } = Lexer.tokenize source in
  let state =
    {
      tokens = Array.of_list tokens;
      position = 0;
      last_stop = 0;
      errors = ref [];
      wildcards = ref [];
      end_of_input = "end of file";
    }
  in
  let file = file state in
  List.iter
    (fun span -> report state span "'_' can only be a pattern")
    !(state.wildcards);
  let errors =
    List.stable_sort
      (fun ((left : Span.t), _) ((right : Span.t), _) ->
        compare left.start right.start)
      (lexical_errors @ List.rev !(state.errors))
  in
  (file, errors)
