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

val foreign_operations : signature list -> bool
val show : file -> string
val dotted : string list -> string
val quote : string -> string
