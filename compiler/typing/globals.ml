module T = Types

let sprintf = Printf.sprintf
let eq_class = "Prelude.Eq"
let ord_class = "Prelude.Ord"
let num_class = "Prelude.Num"
let append_class = "Prelude.Append"
let show_class = "Prelude.Show"

type requirement = {
  capability : string;
  span : Span.t;
  mutable needed : bool;
  mutable callers : requirement list;
}

type entry = Capability of requirement | Class of string * string
type scheme = { variables : string list; context : entry list; type_ : T.t }

type definition =
  | Sum of (string * T.t list) list
  | Record of (string * T.t) list
  | Primitive_type
  | Handler_type

(* [Kvar] stands for a kind not known yet; it is set at most once. *)
type kind = Star | Karrow of kind * kind | Kvar of kind option ref
type data = { parameters : string list; kind : kind; definition : definition }

type constructor = {
  id : string;
  type_id : string;
  tag : int;
  arguments : T.t list;
  parameters : string list;
  fields : string list;
  siblings : (Patterns.shape * int) list;
}

(* [reason] is [None] when the type itself is the [noun], as in "it is a
   function"; otherwise it says which part of the type holds it. *)
type eq_failure = { reason : string option; noun : string }

type value =
  | Function of scheme
  | Method of { class_ : string; parameter : string; scheme : scheme }

(* [kind] is the kind of the class parameter: [* -> *] for [class Map f],
   whose methods mention [f a]. It is [None] when the methods use the
   parameter inconsistently, which is already reported. *)
type class_info = {
  parameter : string;
  kind : kind option;
  methods : (string * scheme) list;
  defaults : string list;
}

type globals = {
  types : (string, data) Hashtbl.t;
  constructors : (string, constructor) Hashtbl.t;
  values : (string, value) Hashtbl.t;
  capabilities : (string, (string * scheme) list) Hashtbl.t;
  classes : (string, class_info) Hashtbl.t;
  instances : (string * string, unit) Hashtbl.t;
  (* The class, type and type variables of each well-formed instance, by
     module and declaration offset. *)
  heads : (string * int, string * string * string list) Hashtbl.t;
  (* The types that have no Eq whatever their type arguments are, with the
     reason: the standard Dict and Set, and types whose definition keeps
     them from it. *)
  no_eq : (string, eq_failure) Hashtbl.t;
  (* The signature of each function, method and operation, by id, with the
     path of its module. An operation's id is its capability's, then its
     name. *)
  signatures : (string, string * Ast.signature) Hashtbl.t;
}

let module_of id =
  match String.rindex_opt id '.' with
  | Some index -> String.sub id 0 index
  | None -> ""

let plural count word =
  sprintf "%d %s%s" count word (if count = 1 then "" else "s")

let report = Resolve.report

(* What is left of a signature's type after [count] parameters: its result
   type when [count] is the number of parameters. *)
let rec nth_type (type_ : Ast.type_) count =
  match type_.value with
  | _ when count = 0 -> Some type_
  | Function_type (_, result) -> nth_type result (count - 1)
  | _ -> None

let parameter_type type_ index =
  match nth_type type_ index with
  | Some { value = Function_type (parameter, _); _ } -> Some parameter
  | _ -> None

(* A note that points into the signature of [id] at the part [find]
   returns. *)
let signature_note g id find message =
  match Hashtbl.find_opt g.signatures id with
  | Some (path, (signature : Ast.signature)) -> (
      match find signature.value.signature_type with
      | Some (part : Ast.type_) ->
          [ { Diagnostic.path; span = part.span; message } ]
      | None -> [])
  | None -> []

let rec rigids found type_ =
  match T.repr type_ with
  | T.Rigid name -> if List.mem name found then found else found @ [ name ]
  | App (left, right) | Arrow (left, right) -> rigids (rigids found left) right
  | Tuple types -> List.fold_left rigids found types
  | Var _ | Con _ | Error -> found

let rec has_error type_ =
  match T.repr type_ with
  | T.Error -> true
  | App (left, right) | Arrow (left, right) -> has_error left || has_error right
  | Tuple types -> List.exists has_error types
  | Var _ | Con _ | Rigid _ -> false

let arrows arguments result =
  List.fold_right
    (fun argument result -> T.Arrow (argument, result))
    arguments result

let unique_counter = ref 0

let unique name =
  incr unique_counter;
  T.Rigid (sprintf "%s#%d" name !unique_counter)
