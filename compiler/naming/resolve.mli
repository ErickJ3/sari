type import_entry

type env = {
  module_ : Interface.module_;
  imports : import_entry list;
  recovery : import_entry list;
  prelude : Interface.interface option;
  all_fields : (string, bool) Hashtbl.t;
      (** The field names declared in the program of each root that loads this
          module, as if that root were checked alone, mapped to whether every
          such program declares the name. *)
  std_names : string list;
  mutable unchecked_names : Span.t list;
}

type 'a found = Found of 'a | Missing | Ambiguous | Unchecked

type member =
  | Member of string
  | Operation of { capability : string; operation : string }

val report : ?related:Diagnostic.related list -> env -> Span.t -> string -> unit
val lookup_type : env -> string list -> Interface.type_level found

val owner_of :
  env -> (Interface.interface -> ('a, 'b) Hashtbl.t) -> 'a -> string option

val is_upper : string -> bool
val lookup_member : env -> string list -> string -> member found
val qualifiers_of : Ast.expression -> string list option

val program :
  ?std:(string * string) list ->
  ?packages:(string -> (string * string) list) ->
  ?buffer:(string -> string option) ->
  ?root:string ->
  (string * string) list ->
  env list

val providers : Loader.root list -> env list
val errors : env list -> (string * string * Diagnostic.t list) list
