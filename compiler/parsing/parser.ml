open Ast
open Parse_state
open Parse_type
open Parse_expression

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

let parse ~path source =
  let { Lexer.tokens; errors = lexical_errors; _ } =
    Lexer.tokenize ~path source
  in
  let state =
    {
      tokens = Array.of_list tokens;
      position = 0;
      last_stop = 0;
      errors = ref [];
      wildcards = ref [];
      end_of_input = "end of file";
      path;
      source;
      quiet_lines = ref [];
    }
  in
  let file = file state in
  List.iter
    (fun span -> report state span "'_' can only be a pattern")
    !(state.wildcards);
  let errors =
    List.stable_sort Diagnostic.by_start
      (lexical_errors
      @ List.filter
          (fun ({ span; _ } : Diagnostic.t) ->
            not
              (List.exists
                 (fun (quiet : Span.t) ->
                   span.start >= quiet.start && span.start < quiet.stop)
                 !(state.quiet_lines)))
          (List.rev !(state.errors)))
  in
  (file, errors)
