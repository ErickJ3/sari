type kind = Type_kind | Capability_kind | Class_kind

type type_level = {
  kind : kind;
  members : string list;
  id : string;
  span : Span.t;  (** The name in the declaration. *)
}

type interface = {
  owner : string;
  values : (string, Span.t) Hashtbl.t;
  constructors : (string, Span.t) Hashtbl.t;
  types : (string, type_level) Hashtbl.t;
  fields : (string, unit) Hashtbl.t;
}

type origin = User | Standard | Private

type module_ = {
  name : string;
  path : string;
  source : string;
  file : Ast.file;
  origin : origin;
  errors : Diagnostic.t list ref;
  local_uses : (Span.t * Span.t) list ref;
  interface : interface;
  mutable imports : (Ast.import * module_ option) list;
  mutable std_imports : (Ast.import * module_ option) list;
      (** The standard modules the file names without a [use]. *)
}

val error :
  ?related:Diagnostic.related list -> module_ -> Span.t -> string -> unit

val duplicate : module_ -> Span.t -> string -> first:Span.t -> unit
(** Reports a second declaration of a name, pointing to the [first]. *)

val last : 'a list -> 'a
val init : 'a list -> 'a list
val distinct : module_ -> Ast.name list -> unit
val build_interface : module_ -> unit
