type 'a node = { value : 'a; span : Span.t }
type name = string node
type path = string list node

type type_ = type_kind node

and type_kind =
  | Type_name of string list
  | Type_variable of string
  | Type_application of type_ * type_ list
  | Function_type of type_ * type_
  | Unit_type
  | Tuple_type of type_ list

type pattern = pattern_kind node

and pattern_kind =
  | Wildcard
  | Variable_pattern of string
  | Constructor_pattern of path * pattern list
  | Int_pattern of string
  | Text_pattern of string
  | Unit_pattern
  | Tuple_pattern of pattern list
  | List_pattern of pattern list * pattern option

type expression = expression_kind node

and expression_kind =
  | Variable of string
  | Constructor of string
  | Int of string
  | Float of string
  | Text of text_part list
  | Field_function of string
  | Unit
  | Tuple of expression list
  | List_literal of expression list * expression option
  | Access of expression * name
  | Application of expression * expression list
  | Try of expression
  | Not of expression
  | Binary of name * expression * expression
  | Update of expression * (name * expression) list
  | When of expression * (pattern * expression) list
  | If of expression * expression * expression
  | Lambda of pattern list * expression
  | Handler of path * equation list
  | Block of statement list

and text_part = Literal of string node | Interpolation of expression
and statement = statement_kind node

and statement_kind =
  | With of expression list
  | Binding of pattern * expression
  | Local_equation of equation
  | Expression of expression

and equation = equation_fields node

and equation_fields = {
  name : name;
  parameters : pattern list;
  body : expression;
}

type signature = signature_fields node

and signature_fields = {
  subject : name;
  context : type_ list;
  signature_type : type_;
  symbol : name option;
}

type declaration = declaration_kind node

and declaration_kind =
  | Type of { name : name; parameters : name list; definition : definition }
  | Capability of { name : name; operations : signature list }
  | Class of {
      name : name;
      parameter : name;
      methods : (signature * equation list) list;
    }
  | Instance of {
      class_name : path;
      instance_type : type_;
      equations : equation list;
    }
  | Signature of signature
  | Equation of equation
  | Test of { description : string node; body : expression }

and definition =
  | Variants of (name * type_ list) list
  | Fields of (name * type_) list
  | Primitive

type import = { module_name : path; alias : name option }
type file = { imports : import list; declarations : declaration list }

(* When a list does not fit on one line, its first [keep] items stay on the
   opening line and every other item gets a line of its own. *)
type sexp = Atom of string | List of int * sexp list

let width = 80
let node ?(keep = 1) head items = List (keep, Atom head :: items)
let dotted = String.concat "."

let quote text =
  let buffer = Buffer.create (String.length text + 2) in
  Buffer.add_char buffer '"';
  String.iter
    (function
      | '"' -> Buffer.add_string buffer "\\\""
      | '\\' -> Buffer.add_string buffer "\\\\"
      | '\n' -> Buffer.add_string buffer "\\n"
      | '\t' -> Buffer.add_string buffer "\\t"
      | character -> Buffer.add_char buffer character)
    text;
  Buffer.add_char buffer '"';
  Buffer.contents buffer

let rec type_sexp (type_ : type_) =
  match type_.value with
  | Type_name path -> Atom (dotted path)
  | Type_variable name -> Atom name
  | Type_application (head, arguments) ->
      List (1, List.map type_sexp (head :: arguments))
  | Function_type (argument, result) ->
      node "->" [ type_sexp argument; type_sexp result ]
  | Unit_type -> Atom "()"
  | Tuple_type types -> node "tuple" (List.map type_sexp types)

let tail_sexp sexp = function
  | None -> []
  | Some tail -> [ Atom "|"; sexp tail ]

let rec pattern_sexp (pattern : pattern) =
  match pattern.value with
  | Wildcard -> Atom "_"
  | Variable_pattern name | Int_pattern name -> Atom name
  | Constructor_pattern (path, []) -> Atom (dotted path.value)
  | Constructor_pattern (path, arguments) ->
      List (1, Atom (dotted path.value) :: List.map pattern_sexp arguments)
  | Text_pattern text -> Atom (quote text)
  | Unit_pattern -> Atom "()"
  | Tuple_pattern patterns -> node "tuple" (List.map pattern_sexp patterns)
  | List_pattern (patterns, tail) ->
      node "list" (List.map pattern_sexp patterns @ tail_sexp pattern_sexp tail)

let rec expression_sexp (expression : expression) =
  match expression.value with
  | Variable name | Constructor name | Int name | Float name -> Atom name
  | Text [] -> Atom (quote "")
  | Text [ Literal literal ] -> Atom (quote literal.value)
  | Text parts ->
      node "text"
        (List.map
           (function
             | Literal literal -> Atom (quote literal.value)
             | Interpolation expression -> expression_sexp expression)
           parts)
  | Field_function name -> Atom ("." ^ name)
  | Unit -> Atom "()"
  | Tuple items -> node "tuple" (List.map expression_sexp items)
  | List_literal (items, tail) ->
      node "list"
        (List.map expression_sexp items @ tail_sexp expression_sexp tail)
  | Access (target, member) -> (
      match expression_sexp target with
      | Atom target -> Atom (target ^ "." ^ member.value)
      | target -> node "." [ target; Atom member.value ])
  | Application (callee, arguments) ->
      List (1, List.map expression_sexp (callee :: arguments))
  | Try operand -> node "try" [ expression_sexp operand ]
  | Not operand -> node "not" [ expression_sexp operand ]
  | Binary (operator, left, right) ->
      node operator.value [ expression_sexp left; expression_sexp right ]
  | Update (target, fields) ->
      node ~keep:2 "update"
        (expression_sexp target
        :: List.map
             (fun (field, value) ->
               node ~keep:2 "=" [ Atom field.value; expression_sexp value ])
             fields)
  | When (subject, branches) ->
      node ~keep:2 "when"
        (expression_sexp subject
        :: List.map
             (fun (pattern, result) ->
               node ~keep:2 "->"
                 [ pattern_sexp pattern; expression_sexp result ])
             branches)
  | If (condition, then_branch, else_branch) ->
      node ~keep:2 "if"
        (List.map expression_sexp [ condition; then_branch; else_branch ])
  | Lambda (parameters, result) ->
      node
        ~keep:(List.length parameters + 2)
        "\\"
        (List.map pattern_sexp parameters
        @ [ Atom "->"; expression_sexp result ])
  | Handler (capability, equations) ->
      node ~keep:2 "where"
        (Atom (dotted capability.value) :: List.map equation_sexp equations)
  | Block statements -> node "block" (List.map statement_sexp statements)

and statement_sexp (statement : statement) =
  match statement.value with
  | With handlers -> node "with" (List.map expression_sexp handlers)
  | Binding (pattern, value) ->
      node ~keep:2 "let" [ pattern_sexp pattern; expression_sexp value ]
  | Local_equation equation -> equation_sexp equation
  | Expression expression -> expression_sexp expression

and equation_sexp (equation : equation) =
  let { name; parameters; body } = equation.value in
  let head =
    match parameters with
    | [] -> Atom name.value
    | _ -> List (1, Atom name.value :: List.map pattern_sexp parameters)
  in
  node ~keep:2 "=" [ head; expression_sexp body ]

let foreign_operations = function
  | { value = { symbol = Some _; _ }; _ } :: _ -> true
  | _ -> false

let signature_sexp (signature : signature) =
  let { subject; context; signature_type; symbol } = signature.value in
  let context =
    match context with
    | [] -> []
    | constraints -> [ node "context" (List.map type_sexp constraints) ]
  in
  match symbol with
  | Some symbol ->
      node ~keep:2 "binding"
        [
          Atom subject.value;
          type_sexp signature_type;
          Atom (quote symbol.value);
        ]
  | None ->
      node ~keep:2 "signature"
        ((Atom subject.value :: context) @ [ type_sexp signature_type ])

let declaration_sexp (declaration : declaration) =
  match declaration.value with
  | Type { name; parameters; definition } ->
      let head =
        match parameters with
        | [] -> Atom name.value
        | _ ->
            List
              ( 1,
                List.map
                  (fun (parameter : name) -> Atom parameter.value)
                  (name :: parameters) )
      in
      let items =
        match definition with
        | Variants variants ->
            List.map
              (fun ((variant : name), arguments) ->
                node "variant"
                  (Atom variant.value :: List.map type_sexp arguments))
              variants
        | Fields fields ->
            List.map
              (fun ((field : name), type_) ->
                node "field" [ Atom field.value; type_sexp type_ ])
              fields
        | Primitive -> []
      in
      node ~keep:2 "type" (head :: items)
  | Capability { name; operations } ->
      node ~keep:2
        (if foreign_operations operations then "foreign capability"
         else "capability")
        (Atom name.value :: List.map signature_sexp operations)
  | Class { name; parameter; methods } ->
      node ~keep:3 "class"
        (Atom name.value :: Atom parameter.value
        :: List.map
             (fun (signature, defaults) ->
               node "method"
                 (signature_sexp signature :: List.map equation_sexp defaults))
             methods)
  | Instance { class_name; instance_type; equations } ->
      node ~keep:3 "instance"
        (Atom (dotted class_name.value)
        :: type_sexp instance_type
        :: List.map equation_sexp equations)
  | Signature ({ value = { symbol = Some _; _ }; _ } as binding) ->
      node "foreign trusted_pure" [ signature_sexp binding ]
  | Signature signature -> signature_sexp signature
  | Equation equation -> equation_sexp equation
  | Test { description; body } ->
      node ~keep:2 "test"
        [ Atom (quote description.value); expression_sexp body ]

let import_sexp { module_name; alias } =
  let alias =
    match alias with
    | None -> []
    | Some alias -> [ Atom "as"; Atom alias.value ]
  in
  node "use" (Atom (dotted module_name.value) :: alias)

let rec flat = function
  | Atom atom -> atom
  | List (_, items) -> "(" ^ String.concat " " (List.map flat items) ^ ")"

let rec render buffer indent sexp =
  let text = flat sexp in
  match sexp with
  | List (keep, items) when indent + String.length text > width ->
      let opening = List.filteri (fun index _ -> index < keep) items in
      let rest = List.filteri (fun index _ -> index >= keep) items in
      Buffer.add_string buffer ("(" ^ String.concat " " (List.map flat opening));
      List.iter
        (fun item ->
          Buffer.add_char buffer '\n';
          Buffer.add_string buffer (String.make (indent + 2) ' ');
          render buffer (indent + 2) item)
        rest;
      Buffer.add_char buffer ')'
  | _ -> Buffer.add_string buffer text

let show { imports; declarations } =
  let buffer = Buffer.create 4096 in
  render buffer 0
    (node "file"
       (List.map import_sexp imports @ List.map declaration_sexp declarations));
  Buffer.add_char buffer '\n';
  Buffer.contents buffer
