(* The checked program, for the interpreter. Every name is resolved to its
   declaration ([Module.name]), operators are calls, and what a context asks
   for is passed explicitly:

     largest : Ord a => List a -> Maybe a     a function with a context takes
     check : Net, Clock => Text -> Report     one implicit argument per entry,
                                              in order, before its own

   An implicit argument is named after its entry: [Prelude.Ord a] for a class
   constraint, [Net.Net] for a capability. A [with] statement binds the
   capability's name to its handler for the statements after it, so an
   operation call reads the handler from the lexical environment, and a
   function value keeps the handlers of the place it was written. *)

type id = string

type evidence =
  | Instance of { class_ : id; type_ : id }
  | Implicit of string
  | Structural
  | Unresolved

type pattern =
  | Wildcard
  | Bind of string
  | Constructor of { name : id; tag : int; arguments : pattern list }
  | Int of Int64.t
  | Text of string
  | Unit
  | Tuple of pattern list
  | List of pattern list * pattern option

type expression = { kind : kind; type_ : Types.t; span : Span.t }

and kind =
  | Local of string
  | Global of { name : id; evidence : evidence ref list }
  | Method of { class_ : id; name : string; evidence : evidence ref }
  | Operation of { capability : id; name : string }
  | Constructor of { name : id; tag : int; arity : int; fields : string list }
  | Int of Int64.t
  | Float of float
  | Text of text_part list
  | Field_function of string
  | Field of expression * string
  | Update of expression * (string * expression) list
  | Unit
  | Tuple of expression list
  | List of expression list * expression option
  | Apply of expression * expression list
  | Try of expression
  | Not of expression
  | And of expression * expression
  | Or of expression * expression
  | Equal of expression * expression
  | Not_equal of expression * expression
  (* [compare] is the [Ord] method; the operator tests its result's sign. *)
  | Compare of {
      operator : string;
      compare : expression;
      left : expression;
      right : expression;
    }
  | Pipe of expression * expression
  (* [forward] is [>>]: [left] is applied first. Operands are evaluated left
     to right either way. *)
  | Compose of { forward : bool; left : expression; right : expression }
  | If of expression * expression * expression
  | When of expression * (pattern * expression) list
  | Lambda of pattern list * expression
  | Handler of { capability : id; operations : (string * clause list) list }
  | Block of statement list
  | Invalid

(* A [Part] is already text: an interpolation is a call to [show]. *)
and text_part = Literal of string | Part of expression

and statement =
  (* Each handler value knows its capability. *)
  | With of expression list
  | Binding of pattern * expression
  | Local_function of string * clause list
  | Expression of expression

and clause = { parameters : pattern list; body : expression }

type constructor = {
  constructor : id;
  tag : int;
  arity : int;
  fields : string list;
}

(* An empty [clauses] or a method missing from [Instance.methods] in a
   standard module is a primitive. [type_] is the function's signature, its
   type variables rigid. *)
type declaration =
  | Function of {
      name : id;
      implicits : string list;
      clauses : clause list;
      type_ : Types.t;
    }
  | Class of {
      name : id;
      methods : string list;
      defaults : (string * clause list) list;
      implicit : string;
    }
  | Instance of {
      class_ : id;
      type_ : id;
      methods : (string * clause list) list;
    }
  | Type of { name : id; constructors : constructor list }
  | Capability of { name : id; operations : string list }
  | Test of { description : string; span : Span.t; body : expression }

(* [names] has the type of each name that is not an expression: a variable
   of a pattern, the name of an equation, a field of an update, and a
   constructor or field where its type declares it. *)
type module_ = {
  name : string;
  declarations : declaration list;
  foreign : Foreign_binding.t list;
  names : (Span.t * string * Types.t) list;
}
