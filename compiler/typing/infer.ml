open Ast
module T = Types

let sprintf = Printf.sprintf
let eq_class = "Prelude.Eq"
let ord_class = "Prelude.Ord"
let num_class = "Prelude.Num"
let append_class = "Prelude.Append"
let show_class = "Prelude.Show"

type entry = Capability of string | Class of string * string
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
  (* The types whose definition keeps them from having Eq whatever their
     type arguments are, with the reason. *)
  no_eq : (string, eq_failure) Hashtbl.t;
}

let module_of id =
  match String.rindex_opt id '.' with
  | Some index -> String.sub id 0 index
  | None -> ""

let plural count word =
  sprintf "%d %s%s" count word (if count = 1 then "" else "s")

let report = Resolve.report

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

let rec krepr = function
  | Kvar { contents = Some kind } -> krepr kind
  | kind -> kind

let fresh_kind () = Kvar (ref None)

let rec occurs_kind cell kind =
  match krepr kind with
  | Kvar other -> cell == other
  | Karrow (parameter, result) ->
      occurs_kind cell parameter || occurs_kind cell result
  | Star -> false

(* shortcut: a failed unification keeps the kinds it set before failing,
   which can add a follow-up error; add a trail if that shows up in real
   programs. *)
let rec unify_kinds left right =
  match (krepr left, krepr right) with
  | Star, Star -> true
  | Kvar cell, Kvar other when cell == other -> true
  | Kvar cell, kind | kind, Kvar cell ->
      if occurs_kind cell kind then false
      else (
        cell := Some kind;
        true)
  | Karrow (parameter, result), Karrow (parameter', result') ->
      unify_kinds parameter parameter' && unify_kinds result result'
  | _ -> false

let rec default_kind kind =
  match krepr kind with
  | Kvar cell ->
      cell := Some Star;
      Star
  | Karrow (parameter, result) ->
      Karrow (default_kind parameter, default_kind result)
  | Star -> Star

let rec kind_arity kind =
  match krepr kind with Karrow (_, result) -> 1 + kind_arity result | _ -> 0

let takes kind =
  match kind_arity kind with
  | 0 -> "no type arguments"
  | count -> plural count "type argument"

let show_kind kind =
  match kind_arity kind with
  | 0 -> "a type"
  | count -> "a type that takes " ^ plural count "type argument"

let type_kind g id =
  match Hashtbl.find_opt g.types id with Some data -> data.kind | None -> Star

let variable_kind variables name =
  match Hashtbl.find_opt variables name with
  | Some kind -> kind
  | None ->
      let kind = fresh_kind () in
      Hashtbl.add variables name kind;
      kind

(* Set by every kind error, so a class can tell whether its methods agree on
   the kind of its parameter. *)
let kind_failed = ref false

let kind_error env span message =
  kind_failed := true;
  report env span message

let variable_message name =
  sprintf "type variable %s is used with different numbers of type arguments"
    name

let too_many g env (head : type_) count =
  match head.value with
  | Type_variable name -> variable_message name
  | Type_name names -> (
      match Resolve.lookup_type env names with
      | Found { id; _ } ->
          sprintf "%s takes %s, found %d" (dotted names)
            (takes (type_kind g id))
            count
      | _ -> "")
  | _ -> Type_text.type_text 0 head ^ " takes no type arguments"

(* Converts a written type that must have kind [expected], inferring the
   kinds of its type variables into [variables]. [owner] names the type that
   takes it as an argument. A type of the wrong kind becomes [T.Error]. *)
let rec check_kind g env variables expected owner (type_ : type_) =
  let converted, kind = infer_kind g env variables type_ in
  if unify_kinds kind expected then converted
  else
    let head, count =
      match type_.value with
      | Type_application (head, arguments) -> (head, List.length arguments)
      | _ -> (type_, 0)
    in
    kind_error env type_.span
      (match (head.value, owner) with
      | Type_variable name, _ -> variable_message name
      | Type_name _, _ when kind_arity expected = 0 -> too_many g env head count
      | _, Some owner ->
          sprintf "%s expects %s, found %s" owner (show_kind expected)
            (Type_text.type_text 0 type_)
      | _ ->
          sprintf "expected %s, found %s" (show_kind expected)
            (Type_text.type_text 0 type_));
    T.Error

and infer_kind g env variables (type_ : type_) =
  let star = check_kind g env variables Star None in
  match type_.value with
  | Type_name names -> (
      match Resolve.lookup_type env names with
      | Found { kind = Resolve.Type_kind | Resolve.Capability_kind; id; _ } ->
          (T.Con id, type_kind g id)
      | _ -> (T.Error, fresh_kind ()))
  | Type_variable name -> (T.Rigid name, variable_kind variables name)
  | Type_application (head, arguments) ->
      let converted, kind = infer_kind g env variables head in
      let owner = Some (Type_text.type_text 2 head) in
      let rec apply converted kind = function
        | [] -> (converted, kind)
        | argument :: rest -> (
            let kind =
              match krepr kind with
              | Kvar cell ->
                  let arrow = Karrow (fresh_kind (), fresh_kind ()) in
                  cell := Some arrow;
                  arrow
              | kind -> kind
            in
            match kind with
            | Karrow (parameter, result) ->
                let argument =
                  check_kind g env variables parameter owner argument
                in
                apply (T.App (converted, argument)) result rest
            | _ ->
                kind_error env type_.span
                  (too_many g env head (List.length arguments));
                (T.Error, fresh_kind ()))
      in
      apply converted kind arguments
  | Function_type (argument, result) ->
      let argument = star argument in
      (T.Arrow (argument, star result), Star)
  | Unit_type -> (T.unit, Star)
  | Tuple_type types -> (T.Tuple (List.map star types), Star)

let convert g env variables type_ = check_kind g env variables Star None type_

let context g env kinds (signature : signature) type_ =
  let variables = rigids [] type_ in
  List.filter_map
    (fun (constraint_ : type_) ->
      let head, arguments =
        match constraint_.value with
        | Type_application (head, arguments) -> (head, arguments)
        | _ -> (constraint_, [])
      in
      match head.value with
      | Type_name names -> (
          match Resolve.lookup_type env names with
          | Found { kind = Capability_kind; id; _ } ->
              if arguments = [] then Some (Capability id)
              else (
                report env constraint_.span
                  (sprintf "capability %s takes no type arguments"
                     (dotted names));
                None)
          | Found { kind = Class_kind; id; _ } -> (
              match arguments with
              | [ { value = Type_variable variable; span } ] ->
                  if List.mem variable variables then (
                    (match Hashtbl.find_opt g.classes id with
                    | Some { kind = Some class_kind; _ } ->
                        let kind =
                          default_kind (variable_kind kinds variable)
                        in
                        if not (unify_kinds kind class_kind) then
                          report env constraint_.span
                            (sprintf
                               "%s applies to types that take %s, but %s takes \
                                %s"
                               (dotted names) (takes class_kind) variable
                               (takes kind))
                    | _ -> ());
                    Some (Class (id, variable)))
                  else (
                    report env span
                      (sprintf "type variable %s does not occur in the type"
                         variable);
                    None)
              | _ ->
                  report env constraint_.span
                    (sprintf "class %s applies to one type variable"
                       (dotted names));
                  None)
          | _ -> None)
      | _ -> None)
    signature.value.context

let scheme_of g env (signature : signature) =
  let kinds = Hashtbl.create 8 in
  let type_ = convert g env kinds signature.value.signature_type in
  {
    variables = rigids [] type_;
    context = context g env kinds signature type_;
    type_;
  }

let no_context env what (signature : signature) =
  if signature.value.context <> [] then
    report env signature.value.subject.span
      (sprintf "%s cannot have a context" what)

let qualify (env : Resolve.env) name = env.module_.name ^ "." ^ name

let first table key value =
  if not (Hashtbl.mem table key) then Hashtbl.add table key value

let register_types g (env : Resolve.env) =
  List.iter
    (fun (declaration : declaration) ->
      match declaration.value with
      | Type { name; parameters; definition } ->
          (* A primitive has no definition to infer from, and its parameters
             must not take the kinds of its first uses. *)
          let parameter_kind () =
            match definition with Primitive -> Star | _ -> fresh_kind ()
          in
          Hashtbl.replace g.types (qualify env name.value)
            {
              parameters = List.map (fun (p : name) -> p.value) parameters;
              kind =
                List.fold_right
                  (fun _ kind -> Karrow (parameter_kind (), kind))
                  parameters Star;
              definition = Primitive_type;
            }
      | Capability { name; _ } ->
          Hashtbl.replace g.types (qualify env name.value)
            { parameters = []; kind = Star; definition = Handler_type }
      | _ -> ())
    env.module_.file.declarations

(* Runs for every module before any kind is defaulted, so the kinds of all
   type declarations are inferred together, in any order and with
   recursion. *)
let register_definitions g (env : Resolve.env) =
  List.iter
    (fun (declaration : declaration) ->
      match declaration.value with
      | Type { name; parameters; definition } -> (
          let parameters = List.map (fun (p : name) -> p.value) parameters in
          let type_id = qualify env name.value in
          let data = Hashtbl.find g.types type_id in
          let kinds = Hashtbl.create 8 in
          let rec bind parameters kind =
            match (parameters, kind) with
            | parameter :: parameters, Karrow (parameter_kind, result) ->
                Hashtbl.replace kinds parameter parameter_kind;
                bind parameters result
            | _ -> ()
          in
          bind parameters data.kind;
          let convert = convert g env kinds in
          let add_constructors variants fields =
            let siblings =
              List.map
                (fun (variant, arguments) ->
                  (Patterns.Variant variant, List.length arguments))
                variants
            in
            List.iteri
              (fun tag (variant, arguments) ->
                let id = qualify env variant in
                first g.constructors id
                  { id; type_id; tag; arguments; parameters; fields; siblings })
              variants
          in
          match definition with
          | Variants variants ->
              let variants =
                List.map
                  (fun ((variant : name), arguments) ->
                    (variant.value, List.map convert arguments))
                  variants
              in
              Hashtbl.replace g.types type_id
                { data with definition = Sum variants };
              add_constructors variants []
          | Fields fields ->
              let fields =
                List.map
                  (fun ((field : name), type_) -> (field.value, convert type_))
                  fields
              in
              Hashtbl.replace g.types type_id
                { data with definition = Record fields };
              add_constructors
                [ (name.value, List.map snd fields) ]
                (List.map fst fields)
          | Primitive -> ())
      | _ -> ())
    env.module_.file.declarations

let register g (env : Resolve.env) =
  List.iter
    (fun (declaration : declaration) ->
      match declaration.value with
      | Capability { name; operations } ->
          Hashtbl.replace g.capabilities (qualify env name.value)
            (List.map
               (fun (operation : signature) ->
                 no_context env "an operation" operation;
                 let type_ =
                   convert g env (Hashtbl.create 8)
                     operation.value.signature_type
                 in
                 ( operation.value.subject.value,
                   { variables = rigids [] type_; context = []; type_ } ))
               operations)
      | Class { name; parameter; methods } ->
          let class_ = qualify env name.value in
          let parameter_kind = fresh_kind () in
          kind_failed := false;
          let methods, defaults =
            List.split
              (List.map
                 (fun ((signature : signature), defaults) ->
                   no_context env "a method" signature;
                   let kinds = Hashtbl.create 8 in
                   Hashtbl.add kinds parameter.value parameter_kind;
                   let type_ =
                     convert g env kinds signature.value.signature_type
                   in
                   let method_ = signature.value.subject.value in
                   ( ( method_,
                       {
                         variables = rigids [ parameter.value ] type_;
                         context = [];
                         type_;
                       } ),
                     if defaults = [] then None else Some method_ ))
                 methods)
          in
          Hashtbl.replace g.classes class_
            {
              parameter = parameter.value;
              kind =
                (if !kind_failed then None
                 else Some (default_kind parameter_kind));
              methods;
              defaults = List.filter_map Fun.id defaults;
            };
          List.iter
            (fun (method_, scheme) ->
              first g.values (qualify env method_)
                (Method { class_; parameter = parameter.value; scheme }))
            methods
      | _ -> ())
    env.module_.file.declarations

(* Runs once every class is registered, since a constraint compares the kind
   of its variable with the kind of the class parameter. *)
let register_signatures g (env : Resolve.env) =
  List.iter
    (fun (declaration : declaration) ->
      match declaration.value with
      | Signature signature ->
          first g.values
            (qualify env signature.value.subject.value)
            (Function (scheme_of g env signature))
      | _ -> ())
    env.module_.file.declarations

let instance_head env (type_ : type_) =
  let named names =
    match Resolve.lookup_type env names with
    | Found { kind = Type_kind | Capability_kind; id; _ } -> Some id
    | _ -> None
  in
  let malformed () =
    report env type_.span
      "an instance is for a named type applied to distinct type variables";
    None
  in
  match type_.value with
  | Type_name names -> Option.map (fun id -> (id, [])) (named names)
  | Type_application ({ value = Type_name names; _ }, arguments) ->
      let variables =
        List.filter_map
          (function
            | { value = Type_variable name; _ } -> Some name | _ -> None)
          arguments
      in
      if
        List.length variables <> List.length arguments
        || List.length (List.sort_uniq compare variables)
           <> List.length variables
      then malformed ()
      else Option.map (fun id -> (id, variables)) (named names)
  | _ -> malformed ()

let register_instances g (env : Resolve.env) =
  let here = env.module_.name in
  List.iter
    (fun (declaration : declaration) ->
      match declaration.value with
      | Instance { class_name; instance_type; _ } -> (
          match Resolve.lookup_type env class_name.value with
          | Found { kind = Class_kind; id = class_; _ } -> (
              match instance_head env instance_type with
              | None -> ()
              | Some (type_id, variables) ->
                  let info = Hashtbl.find g.classes class_ in
                  let rec drop count kind =
                    match krepr kind with
                    | _ when count = 0 -> Some kind
                    | Karrow (_, result) -> drop (count - 1) result
                    | _ -> None
                  in
                  let misfit =
                    match info.kind with
                    | Some class_kind -> (
                        match
                          drop (List.length variables) (type_kind g type_id)
                        with
                        | Some kind when unify_kinds kind class_kind -> None
                        | _ -> Some class_kind)
                    | None -> None
                  in
                  let shown = T.short class_ ^ " " ^ T.short type_id in
                  if class_ = eq_class then
                    report env class_name.span
                      "instance Eq is not allowed: every type without \
                       functions or handlers has Eq"
                  else if Option.is_some misfit then
                    report env instance_type.span
                      (sprintf "%s needs a type that takes %s, found %s"
                         (T.short class_)
                         (plural
                            (Option.fold ~none:0 ~some:kind_arity misfit)
                            "more type argument")
                         (T.short type_id))
                  else if module_of class_ <> here && module_of type_id <> here
                  then
                    report env class_name.span
                      (sprintf
                         "instance %s must be declared in the module of %s or \
                          of %s"
                         shown (T.short class_) (T.short type_id))
                  else if Hashtbl.mem g.instances (class_, type_id) then
                    report env class_name.span ("duplicate instance " ^ shown)
                  else (
                    Hashtbl.add g.instances (class_, type_id) ();
                    Hashtbl.add g.heads
                      (here, declaration.span.start)
                      (class_, type_id, variables)))
          | _ -> ())
      | _ -> ())
    env.module_.file.declarations

type pending_field = {
  record : T.t;
  field : string;
  result : T.t;
  field_span : Span.t;
}

type pending_class = {
  class_ : string;
  subject : T.t;
  class_span : Span.t;
  evidence : Typed.evidence ref;
}

(* [capabilities] are the types of the handlers in scope: [Con] of a
   capability for a context entry, or the type of a [with] expression, which
   may not be known yet. *)
type scope = {
  locals : (string * T.t) list;
  capabilities : T.t list;
  return : T.t option;
}

type pending_try = {
  operand : T.t;
  operand_span : Span.t;
  return : T.t option;
  yields : T.t;
  try_span : Span.t;
}

type pending_capability = {
  capability : string;
  sources : T.t list;
  need_span : Span.t;
  what : string;
}

(* [context] holds the class constraints of the declaration being checked,
   as (class, type variable). A check that needs a type that is not known
   yet waits until the end of the declaration. *)
type state = {
  g : globals;
  env : Resolve.env;
  context : (string * string) list;
  mutable fields : pending_field list;
  mutable classes : pending_class list;
  mutable tries : pending_try list;
  mutable withs : (T.t * Span.t) list;
  mutable needs : pending_capability list;
}

type bound = { mutable bindings : (string * T.t) list; mutable complete : bool }

let node kind type_ span = { Typed.kind; type_; span }
let invalid span = node Typed.Invalid T.Error span

let mismatch st span ~expected found =
  let show = T.printer () in
  let expected_text = show expected in
  report st.env span
    (sprintf "expected %s, found %s" expected_text (show found));
  T.poison expected;
  T.poison found

let expect st span ~expected found =
  try
    T.unify expected found;
    true
  with T.Mismatch ->
    mismatch st span ~expected found;
    false

let constrain st class_ subject class_span =
  let evidence = ref Typed.Unresolved in
  st.classes <- { class_; subject; class_span; evidence } :: st.classes;
  evidence

(* [None] while a handler of unknown type may still turn out to supply it. A
   [with] expression that is not a handler has its own error, so it counts as
   supplying everything. *)
let supplied st capability sources =
  let supplies source =
    match T.repr source with
    | T.Con id when Hashtbl.mem st.g.capabilities id -> Some (id = capability)
    | T.Var _ -> None
    | _ -> Some true
  in
  let answers = List.map supplies sources in
  if List.mem (Some true) answers then Some true
  else if List.mem None answers then None
  else Some false

let report_need st need =
  report st.env need.need_span
    (sprintf "%s needs capability %s, which is not in scope" need.what
       (T.short need.capability))

let require st scope capability span what =
  let need =
    { capability; sources = scope.capabilities; need_span = span; what }
  in
  match supplied st capability scope.capabilities with
  | Some true -> ()
  | Some false -> report_need st need
  | None -> st.needs <- need :: st.needs

let instantiate scheme =
  let mapping = List.map (fun name -> (name, T.fresh ())) scheme.variables in
  (T.substitute mapping scheme.type_, mapping)

let global st scope id span what =
  match Hashtbl.find_opt st.g.values id with
  | Some (Function scheme) ->
      let type_, mapping = instantiate scheme in
      let evidence =
        List.map
          (function
            | Capability capability ->
                require st scope capability span what;
                ref (Typed.Implicit capability)
            | Class (class_, variable) ->
                constrain st class_ (List.assoc variable mapping) span)
          scheme.context
      in
      node (Typed.Global { name = id; evidence }) type_ span
  | Some (Method { class_; parameter; scheme }) ->
      let type_, mapping = instantiate scheme in
      let evidence = constrain st class_ (List.assoc parameter mapping) span in
      node (Typed.Method { class_; name = T.short id; evidence }) type_ span
  | None -> invalid span

let constructor_type (c : constructor) =
  let mapping = List.map (fun name -> (name, T.fresh ())) c.parameters in
  let result =
    T.apply (T.Con c.type_id) (List.map (fun name -> T.Rigid name) c.parameters)
  in
  (List.map (T.substitute mapping) c.arguments, T.substitute mapping result)

let constructor_value st id span =
  match Hashtbl.find_opt st.g.constructors id with
  | Some c ->
      let arguments, result = constructor_type c in
      node
        (Typed.Constructor
           {
             name = id;
             tag = c.tag;
             arity = List.length arguments;
             fields = c.fields;
           })
        (arrows arguments result) span
  | None -> invalid span

let operation_value st scope capability name span =
  match
    Option.bind
      (Hashtbl.find_opt st.g.capabilities capability)
      (List.assoc_opt name)
  with
  | Some scheme ->
      require st scope capability span (T.short capability ^ "." ^ name);
      node
        (Typed.Operation { capability; name })
        (fst (instantiate scheme))
        span
  | None -> invalid span

let constructor_id st (path : path) =
  match path.value with
  | [ name ] ->
      Option.map
        (fun owner -> owner ^ "." ^ name)
        (Resolve.owner_of st.env (fun i -> i.constructors) name)
  | names -> (
      let member = Resolve.last names in
      match Resolve.lookup_member st.env (Resolve.init names) member with
      | Found (Member owner) -> Some (owner ^ "." ^ member)
      | _ -> None)

let int_literal st span text =
  match
    Int64.of_string_opt (String.concat "" (String.split_on_char '_' text))
  with
  | Some value -> value
  | None ->
      report st.env span "integer literal out of range";
      0L

let literal shape arity = { Patterns.shape; arity; siblings = None }

let tuple arity =
  { Patterns.shape = Tuple; arity; siblings = Some [ (Patterns.Tuple, arity) ] }

(* A pattern whose type is wrong already has its error, so its group of
   cases is left out of the coverage check. *)
let rec pattern st b (p : pattern) expected : Typed.pattern * Patterns.t =
  let expect st span ~expected found =
    if not (expect st span ~expected found) then b.complete <- false
  in
  if T.erroneous expected then b.complete <- false;
  match p.value with
  | Wildcard -> (Typed.Wildcard, Patterns.Any)
  | Variable_pattern name ->
      b.bindings <- (name, expected) :: b.bindings;
      (Typed.Bind name, Any)
  | Int_pattern text ->
      expect st p.span ~expected T.int;
      let value = int_literal st p.span text in
      ( Typed.Int value,
        Constructor (literal (Literal (Int64.to_string value)) 0, []) )
  | Text_pattern text ->
      expect st p.span ~expected T.text;
      (Typed.Text text, Constructor (literal (Literal (quote text)) 0, []))
  | Unit_pattern ->
      expect st p.span ~expected T.unit;
      (Typed.Unit, Constructor (tuple 0, []))
  | Tuple_pattern patterns ->
      let types = List.map (fun _ -> T.fresh ()) patterns in
      expect st p.span ~expected (T.Tuple types);
      let typed, analysed =
        List.split (List.map2 (pattern st b) patterns types)
      in
      (Typed.Tuple typed, Constructor (tuple (List.length patterns), analysed))
  | List_pattern patterns ->
      let element = T.fresh () in
      expect st p.span ~expected (T.list element);
      let typed, analysed =
        List.split (List.map (fun p -> pattern st b p element) patterns)
      in
      ( Typed.List typed,
        Constructor (literal List (List.length patterns), analysed) )
  | Constructor_pattern (path, arguments) -> (
      let ignore_arguments () =
        b.complete <- false;
        List.iter (fun a -> ignore (pattern st b a (T.fresh ()))) arguments;
        (Typed.Wildcard, Patterns.Any)
      in
      match
        Option.bind (constructor_id st path)
          (Hashtbl.find_opt st.g.constructors)
      with
      | None -> ignore_arguments ()
      | Some c ->
          let types, result = constructor_type c in
          expect st p.span ~expected result;
          let arity = List.length types in
          if arity <> List.length arguments then (
            report st.env p.span
              (sprintf "%s takes %s, found %d" (dotted path.value)
                 (plural arity "argument") (List.length arguments));
            ignore_arguments ())
          else
            let typed, analysed =
              List.split (List.map2 (pattern st b) arguments types)
            in
            ( Typed.Constructor { name = c.id; tag = c.tag; arguments = typed },
              Constructor
                ( {
                    shape = Variant (T.short c.id);
                    arity;
                    siblings = Some c.siblings;
                  },
                  analysed ) ))

let new_bound () = { bindings = []; complete = true }

(* Every row is a case, with its span for "unreachable case"; [incomplete] is
   called with the cases no row matches. *)
let coverage st rows incomplete =
  ignore
    (List.fold_left
       (fun previous (span, row) ->
         if not (Patterns.useful previous row) then
           report st.env span "unreachable case";
         previous @ [ row ])
       [] rows);
  let width = match rows with (_, row) :: _ -> List.length row | [] -> 0 in
  match Patterns.missing (List.map snd rows) width with
  | [] -> ()
  | missing ->
      incomplete
        (String.concat ", "
           (List.map Patterns.show_row
              (List.filteri (fun index _ -> index < 3) missing)))

let resolve_field st p =
  let no_field () =
    if Hashtbl.mem st.env.all_fields p.field then
      report st.env p.field_span
        (sprintf "%s has no field %s" (T.show p.record) p.field);
    T.poison p.result
  in
  match T.spine p.record with
  | _ when T.erroneous p.record ->
      T.poison p.result;
      true
  | T.Var _, _ -> false
  | T.Con id, arguments ->
      (match Hashtbl.find_opt st.g.types id with
      | Some { parameters; definition = Record fields; _ }
        when List.length parameters = List.length arguments -> (
          match List.assoc_opt p.field fields with
          | Some type_ ->
              ignore
                (expect st p.field_span ~expected:p.result
                   (T.substitute (List.combine parameters arguments) type_))
          | None -> no_field ())
      | _ -> no_field ());
      true
  | _ ->
      no_field ();
      true

let field st record field result field_span =
  let pending = { record; field; result; field_span } in
  if not (resolve_field st pending) then st.fields <- pending :: st.fields

(* Consecutive equations of one name define one function; a later group of
   the same name is a duplicate and is left out. *)
let group_equations env (equations : equation list) =
  List.fold_right
    (fun (equation : equation) groups ->
      match groups with
      | (name, group) :: rest when name = equation.value.name.value ->
          (name, equation :: group) :: rest
      | _ -> (equation.value.name.value, [ equation ]) :: groups)
    equations []
  |> List.fold_left
       (fun kept ((name, group) as named) ->
         if List.mem_assoc name kept then (
           let first : equation = List.hd group in
           report env first.value.name.span ("duplicate declaration of " ^ name);
           kept)
         else named :: kept)
       []
  |> List.rev

(* How an Eq error names the [index]th type argument of [id]: by the first
   field or variant that holds the parameter. *)
let argument_label (g : globals) id index =
  let fallback = sprintf "type argument %d" (index + 1) in
  match Hashtbl.find_opt g.types id with
  | Some { parameters; definition; _ } when index < List.length parameters -> (
      let parameter = List.nth parameters index in
      let holds type_ = List.mem parameter (rigids [] type_) in
      match definition with
      | Record fields -> (
          match List.find_opt (fun (_, type_) -> holds type_) fields with
          | Some (field, _) -> "field " ^ field
          | None -> fallback)
      | Sum variants -> (
          match
            List.find_opt (fun (_, types) -> List.exists holds types) variants
          with
          | Some (variant, _) -> "variant " ^ variant
          | None -> fallback)
      | Primitive_type -> "an element"
      | Handler_type -> fallback)
  | _ -> fallback

let within label failure =
  let verb =
    if failure.reason = None && not (String.starts_with ~prefix:"variant" label)
    then "is"
    else "holds"
  in
  { failure with reason = Some (sprintf "%s %s %s" label verb failure.noun) }

(* What keeps [type_] from having Eq. A type variable [a], or one applied to
   arguments, is up to [rigid]. A named type looks up its definition in [g.no_eq] and never
   unfolds it, so nested and growing types take one step per argument. *)
let rec eq_failure (g : globals) ~rigid type_ =
  match T.spine type_ with
  | T.Arrow _, _ -> Some { reason = None; noun = "a function" }
  | T.Con id, _ when Hashtbl.mem g.capabilities id ->
      Some { reason = None; noun = "a handler" }
  | T.Rigid name, arguments -> (
      match rigid name arguments with
      | `Fails failure -> Some failure
      | `Holds -> None
      | `Arguments ->
          first_eq_failure g ~rigid
            (List.mapi
               (fun index argument ->
                 (sprintf "type argument %d" (index + 1), argument))
               arguments))
  | T.Tuple types, _ ->
      first_eq_failure g ~rigid
        (List.mapi
           (fun index type_ -> (sprintf "element %d" (index + 1), type_))
           types)
  | T.Con id, arguments -> (
      match Hashtbl.find_opt g.no_eq id with
      | Some failure -> Some failure
      | None ->
          first_eq_failure g ~rigid
            (List.mapi
               (fun index argument -> (argument_label g id index, argument))
               arguments))
  | _ -> None

and first_eq_failure g ~rigid labelled =
  List.find_map
    (fun (label, part) -> Option.map (within label) (eq_failure g ~rigid part))
    labelled

(* A type is in [g.no_eq] when a field or variant holds a function or a
   handler anywhere other than through the type's own parameters. Repeats
   until no type is added, since one type failing can make another fail. *)
let find_no_eq (g : globals) =
  let changed = ref true in
  while !changed do
    changed := false;
    Hashtbl.iter
      (fun id data ->
        if not (Hashtbl.mem g.no_eq id) then
          let components =
            match data.definition with
            | Record fields ->
                List.map
                  (fun (field, type_) -> ("field " ^ field, type_))
                  fields
            | Sum variants ->
                List.concat_map
                  (fun (variant, types) ->
                    List.map (fun type_ -> ("variant " ^ variant, type_)) types)
                  variants
            | Primitive_type | Handler_type -> []
          in
          match
            first_eq_failure g ~rigid:(fun _ _ -> `Arguments) components
          with
          | Some failure ->
              Hashtbl.replace g.no_eq id failure;
              changed := true
          | None -> ())
      g.types
  done

let eq_problem st type_ =
  let rigid name arguments =
    let shown = T.rigid_name name in
    match arguments with
    (* [Eq f] on a variable that takes type arguments is a kind error,
       already reported at its signature. *)
    | _ when List.mem (eq_class, name) st.context -> `Holds
    | [] -> `Fails { reason = None; noun = "the type variable " ^ shown }
    | _ ->
        `Fails
          { reason = None; noun = "an application of type variable " ^ shown }
  in
  match T.spine type_ with
  | T.Rigid name, [] when not (List.mem (eq_class, name) st.context) ->
      let name = T.rigid_name name in
      Some (sprintf "%s has no Eq instance; add Eq %s to the context" name name)
  | _ ->
      Option.map
        (fun failure ->
          sprintf "%s has no Eq: %s" (T.show type_)
            (Option.value failure.reason ~default:("it is " ^ failure.noun)))
        (eq_failure st.g ~rigid type_)

(* Why [type_] has no instance of [class_], when its type is known enough to
   tell. *)
let instance_problem st class_ type_ =
  let type_ = T.zonk type_ in
  let name = T.short class_ in
  match fst (T.spine type_) with
  | _ when T.erroneous type_ -> None
  | T.Var _ -> None
  | _ when class_ = eq_class -> eq_problem st type_
  | T.Rigid variable ->
      if List.mem (class_, variable) st.context then None
      else
        let shown = T.rigid_name variable in
        Some
          (if String.contains variable '#' then
             sprintf "%s has no %s instance" shown name
           else
             sprintf "%s has no %s instance; add %s %s to the context" shown
               name name shown)
  | T.Con id when Hashtbl.mem st.g.instances (class_, id) -> None
  | _ -> Some (sprintf "%s has no %s instance" (T.show type_) name)

let try_shape type_ =
  match T.spine type_ with
  | T.Con "Prelude.Result", [ _; _ ] -> `Result
  | T.Con "Prelude.Maybe", [ _ ] -> `Maybe
  | _ when T.erroneous type_ -> `Error
  | T.Var _, _ -> `Unknown
  | _ -> `Other

(* Settles a [try] once the type of its operand, or the type its function
   returns, says whether it works on a Result or a Maybe. *)
let resolve_try st p ~final =
  let wrong_return return expected =
    try T.unify return expected
    with T.Mismatch ->
      let show = T.printer () in
      let operand = show p.operand in
      let expected_text = show expected in
      report st.env p.try_span
        (sprintf "try on %s needs the function to return %s, found %s" operand
           expected_text (show return));
      T.poison return
  in
  match p.return with
  | None ->
      report st.env p.try_span "try outside a function";
      T.poison p.yields;
      true
  | Some return -> (
      match
        match try_shape p.operand with
        | `Unknown -> try_shape return
        | known -> known
      with
      | `Result ->
          let error = T.fresh () in
          if
            expect st p.operand_span ~expected:(T.result p.yields error)
              p.operand
          then wrong_return return (T.result (T.fresh ()) error);
          true
      | `Maybe ->
          if expect st p.operand_span ~expected:(T.maybe p.yields) p.operand
          then wrong_return return (T.maybe (T.fresh ()));
          true
      | `Error ->
          T.poison p.yields;
          true
      | `Unknown when not final -> false
      | `Unknown | `Other ->
          report st.env p.operand_span
            (sprintf "try needs a Result or a Maybe, found %s"
               (T.show p.operand));
          T.poison p.yields;
          true)

(* Whether the type of a [with] expression is a handler; [None] while it is
   unknown. *)
let with_handler st type_ span ~final =
  match T.spine type_ with
  | T.Con id, [] when Hashtbl.mem st.g.capabilities id -> Some true
  | _ when T.erroneous type_ -> Some true
  | T.Var _, _ when not final -> None
  | _ ->
      report st.env span
        (sprintf "with needs a handler, found %s" (T.show type_));
      T.poison type_;
      Some false

let rec infer st scope (e : expression) : Typed.expression =
  let span = e.span in
  match e.value with
  | Variable name -> (
      match List.assoc_opt name scope.locals with
      | Some type_ -> node (Typed.Local name) type_ span
      | None -> (
          match Resolve.owner_of st.env (fun i -> i.values) name with
          | Some owner -> global st scope (owner ^ "." ^ name) span name
          | None -> invalid span))
  | Constructor name -> (
      match Resolve.owner_of st.env (fun i -> i.constructors) name with
      | Some owner -> constructor_value st (owner ^ "." ^ name) span
      | None -> invalid span)
  | Int text -> node (Typed.Int (int_literal st span text)) T.int span
  | Float text ->
      node
        (Typed.Float
           (float_of_string (String.concat "" (String.split_on_char '_' text))))
        T.float span
  | Text parts ->
      node
        (Typed.Text
           (List.map
              (function
                | Literal literal -> Typed.Literal literal.value
                | Interpolation part -> Typed.Part (show_call st scope part))
              parts))
        T.text span
  | Field_function name ->
      let record = T.fresh () and result = T.fresh () in
      field st record name result span;
      node (Typed.Field_function name) (T.Arrow (record, result)) span
  | Unit -> node Typed.Unit T.unit span
  | Tuple items ->
      let items = List.map (infer st scope) items in
      node (Typed.Tuple items)
        (T.Tuple (List.map (fun (item : Typed.expression) -> item.type_) items))
        span
  | List_literal items ->
      let element = T.fresh () in
      let items = List.map (fun item -> check st scope item element) items in
      node (Typed.List items) (T.list element) span
  | Access (target, member) -> (
      match Resolve.qualifiers_of target with
      | Some qualifiers -> (
          match Resolve.lookup_member st.env qualifiers member.value with
          | Found (Member owner) ->
              let id = owner ^ "." ^ member.value in
              if Resolve.is_upper member.value then constructor_value st id span
              else
                global st scope id span (dotted (qualifiers @ [ member.value ]))
          | Found (Operation { capability; operation }) ->
              operation_value st scope capability operation span
          | _ -> invalid span)
      | None ->
          let target = infer st scope target in
          let result = T.fresh () in
          field st target.type_ member.value result member.span;
          node (Typed.Field (target, member.value)) result span)
  | Application (callee, arguments) ->
      apply st scope (infer st scope callee) arguments span
  | Try operand -> try_ st scope operand span
  | Not operand -> node (Typed.Not (check st scope operand T.bool)) T.bool span
  | Binary (operator, left, right) -> binary st scope operator left right span
  | Update (target, updates) ->
      let target = infer st scope target in
      let updates =
        List.map
          (fun ((name : name), value) ->
            let type_ = T.fresh () in
            field st target.type_ name.value type_ name.span;
            (name.value, check st scope value type_))
          updates
      in
      node (Typed.Update (target, updates)) target.type_ span
  | When _ | If _ | Lambda _ | Block _ -> check st scope e (T.fresh ())
  | Handler (path, equations) -> handler st scope path equations span

and check st scope (e : expression) expected : Typed.expression =
  let span = e.span in
  match e.value with
  | If (condition, then_branch, else_branch) ->
      let condition = check st scope condition T.bool in
      let then_branch = check st scope then_branch expected in
      let else_branch = check st scope else_branch expected in
      node (Typed.If (condition, then_branch, else_branch)) expected span
  | When (subject, branches) ->
      let subject = infer st scope subject in
      let complete = ref true in
      let branches =
        List.map
          (fun ((p : pattern), body) ->
            let b = new_bound () in
            let typed, analysed = pattern st b p subject.type_ in
            if not b.complete then complete := false;
            let body =
              check st
                { scope with locals = b.bindings @ scope.locals }
                body expected
            in
            ((p.span, [ analysed ]), (typed, body)))
          branches
      in
      if !complete then
        coverage st (List.map fst branches) (fun missing ->
            report st.env span ("when does not cover " ^ missing));
      node (Typed.When (subject, List.map snd branches)) expected span
  | Lambda (parameters, body) ->
      let arguments = List.map (fun _ -> T.fresh ()) parameters in
      let result = T.fresh () in
      let type_ = arrows arguments result in
      ignore (expect st span ~expected type_);
      let b = new_bound () in
      let patterns = List.map2 (pattern st b) parameters arguments in
      let body =
        check st
          {
            scope with
            locals = b.bindings @ scope.locals;
            return = Some result;
          }
          body result
      in
      if b.complete then
        coverage st
          [ (span, List.map snd patterns) ]
          (fun missing ->
            report st.env span ("lambda does not cover " ^ missing));
      node (Typed.Lambda (List.map fst patterns, body)) type_ span
  | Block statements -> block st scope statements expected span
  | Binary (operator, left, right) ->
      let typed = binary st scope ~expected operator left right span in
      ignore (expect st span ~expected typed.type_);
      typed
  | _ ->
      let typed = infer st scope e in
      ignore (expect st span ~expected typed.type_);
      typed

and apply st scope callee arguments span =
  let rec go type_ typed = function
    | [] -> (type_, List.rev typed)
    | (argument : expression) :: rest -> (
        match T.repr type_ with
        | _ when T.erroneous type_ ->
            go T.Error (infer st scope argument :: typed) rest
        | T.Arrow (parameter, result) ->
            go result (check st scope argument parameter :: typed) rest
        | T.Var _ ->
            let parameter = T.fresh () and result = T.fresh () in
            T.unify type_ (T.Arrow (parameter, result));
            go result (check st scope argument parameter :: typed) rest
        | other ->
            report st.env argument.span
              (sprintf "too many arguments: %s is not a function" (T.show other));
            go T.Error (infer st scope argument :: typed) rest)
  in
  let type_, arguments = go callee.type_ [] arguments in
  node (Typed.Apply (callee, arguments)) type_ span

and try_ st scope operand span =
  let operand = infer st scope operand in
  let pending =
    {
      operand = operand.type_;
      operand_span = operand.span;
      return = scope.return;
      yields = T.fresh ();
      try_span = span;
    }
  in
  if not (resolve_try st pending ~final:false) then
    st.tries <- pending :: st.tries;
  node (Typed.Try operand) pending.yields span

(* Both operands share one type. A left operand whose type already lacks the
   class is the one error: [x + 1] with [x : a] reports [a has no Num
   instance]. When the operands disagree, or disagree with the [expected]
   type of an arithmetic result, the error goes to the operand that is out
   of line: [items + 1] against [Int] reports [items] only. *)
and binary st scope ?expected (operator : name) left right span =
  let operands class_ ?expected () =
    let left = infer st scope left in
    match instance_problem st class_ left.type_ with
    | Some message ->
        report st.env operator.span message;
        (left, infer st scope right, T.Error, None)
    | None ->
        let right = infer st scope right in
        let fits type_ (operand : Typed.expression) =
          try
            T.unify type_ operand.type_;
            true
          with T.Mismatch -> false
        in
        let type_ =
          if fits left.type_ right then (
            Option.iter
              (fun expected -> ignore (expect st span ~expected left.type_))
              expected;
            left.type_)
          else
            match expected with
            | Some expected when fits expected left ->
                ignore (expect st right.span ~expected right.type_);
                expected
            | Some expected when fits expected right ->
                ignore (expect st left.span ~expected left.type_);
                expected
            | _ ->
                ignore (expect st right.span ~expected:left.type_ right.type_);
                left.type_
        in
        (left, right, type_, Some (constrain st class_ type_ operator.span))
  in
  let method_ class_ name evidence type_ =
    let evidence = Option.value evidence ~default:(ref Typed.Unresolved) in
    node (Typed.Method { class_; name; evidence }) type_ operator.span
  in
  let arithmetic class_ name =
    let left, right, type_, evidence = operands class_ ?expected () in
    let callee = method_ class_ name evidence (arrows [ type_; type_ ] type_) in
    node
      (Typed.Apply (callee, [ left; right ]))
      (match evidence with
      | Some _ -> Option.value expected ~default:type_
      | None -> T.Error)
      span
  in
  match operator.value with
  | "+" -> arithmetic num_class "add"
  | "-" -> arithmetic num_class "subtract"
  | "*" -> arithmetic num_class "multiply"
  | "/" -> arithmetic num_class "divide"
  | "%" -> arithmetic num_class "remainder"
  | "++" -> arithmetic append_class "append"
  | ("==" | "!=") as equality ->
      let left, right, _, _ = operands eq_class () in
      node
        (if equality = "==" then Typed.Equal (left, right)
         else Typed.Not_equal (left, right))
        T.bool span
  | "<" | "<=" | ">" | ">=" ->
      let left, right, type_, evidence = operands ord_class () in
      let compare =
        method_ ord_class "compare" evidence (arrows [ type_; type_ ] T.int)
      in
      node
        (Typed.Compare { operator = operator.value; compare; left; right })
        T.bool span
  | ("and" | "or") as connective ->
      let left = check st scope left T.bool in
      let right = check st scope right T.bool in
      node
        (if connective = "and" then Typed.And (left, right)
         else Typed.Or (left, right))
        T.bool span
  | "|>" ->
      let left = infer st scope left in
      let result = T.fresh () in
      let right = check st scope right (T.Arrow (left.type_, result)) in
      node (Typed.Pipe (left, right)) result span
  | (">>" | "<<") as composition ->
      let a = T.fresh () and b = T.fresh () and c = T.fresh () in
      let forward = composition = ">>" in
      let first = T.Arrow (a, b) and second = T.Arrow (b, c) in
      let left = check st scope left (if forward then first else second) in
      let right = check st scope right (if forward then second else first) in
      node (Typed.Compose { forward; left; right }) (T.Arrow (a, c)) span
  | _ -> invalid span

and show_call st scope part =
  let part = infer st scope part in
  let evidence = constrain st show_class part.type_ part.span in
  let callee =
    node
      (Typed.Method { class_ = show_class; name = "show"; evidence })
      (T.Arrow (part.type_, T.text))
      part.span
  in
  node (Typed.Apply (callee, [ part ])) T.text part.span

and handler st scope (path : path) equations span =
  match Resolve.lookup_type st.env path.value with
  | Found { kind = Capability_kind; id; _ } ->
      let operations =
        Option.value ~default:[] (Hashtbl.find_opt st.g.capabilities id)
      in
      let groups = group_equations st.env equations in
      let defined =
        List.filter_map
          (fun (name, equations) ->
            Option.map
              (fun scheme ->
                let mapping =
                  List.map (fun v -> (v, unique v)) scheme.variables
                in
                ( name,
                  clauses st scope equations
                    (T.substitute mapping scheme.type_)
                    name ))
              (List.assoc_opt name operations))
          groups
      in
      List.iter
        (fun (name, _) ->
          if not (List.mem_assoc name groups) then
            report st.env path.span
              (sprintf "handler for %s does not define %s" (T.short id) name))
        operations;
      node
        (Typed.Handler { capability = id; operations = defined })
        (T.Con id) span
  | _ -> invalid span

and clauses st scope (equations : equation list) type_ name : Typed.clause list
    =
  let first = List.hd equations in
  let count = List.length first.value.parameters in
  let rec peel type_ count =
    if count = 0 then ([], type_)
    else
      match T.repr type_ with
      | T.Arrow (argument, result) ->
          let arguments, result = peel result (count - 1) in
          (argument :: arguments, result)
      | T.Var _ ->
          let argument = T.fresh () and result = T.fresh () in
          T.unify type_ (T.Arrow (argument, result));
          peel type_ count
      | T.Error -> (List.init count (fun _ -> T.Error), T.Error)
      | _ -> raise Exit
  in
  let arguments, result =
    try peel type_ count
    with Exit ->
      let rec takes type_ =
        match T.repr type_ with
        | T.Arrow (_, result) -> 1 + takes result
        | _ -> 0
      in
      report st.env first.value.name.span
        (sprintf "%s has %s, but its type %s takes %d" name
           (plural count "parameter") (T.show type_) (takes type_));
      (List.init count (fun _ -> T.Error), T.Error)
  in
  let complete = ref true in
  let checked =
    List.map
      (fun (equation : equation) ->
        let { name = equation_name; parameters; body } = equation.value in
        if List.length parameters <> count then (
          report st.env equation_name.span
            (sprintf "equations of %s have different numbers of parameters" name);
          complete := false;
          (None, { Typed.parameters = []; body = invalid body.span }))
        else
          let b = new_bound () in
          let patterns = List.map2 (pattern st b) parameters arguments in
          if not b.complete then complete := false;
          let body =
            check st
              {
                scope with
                locals = b.bindings @ scope.locals;
                return = Some result;
              }
              body result
          in
          ( Some (equation.span, List.map snd patterns),
            { Typed.parameters = List.map fst patterns; body } ))
      equations
  in
  if !complete then
    coverage st (List.filter_map fst checked) (fun missing ->
        report st.env first.value.name.span
          (sprintf "equations of %s do not cover %s" name missing));
  List.map snd checked

and block st scope statements expected span =
  let rec go scope (statements : statement list) =
    match statements with
    | [] -> ([], invalid span)
    | [ { value = Expression last; _ } ] -> ([], check st scope last expected)
    | statement :: rest -> (
        let continue scope typed =
          let statements, last = go scope rest in
          (typed :: statements, last)
        in
        match statement.value with
        | With handlers ->
            let handlers = List.map (infer st scope) handlers in
            List.iter
              (fun (handler : Typed.expression) ->
                if
                  with_handler st handler.type_ handler.span ~final:false = None
                then st.withs <- (handler.type_, handler.span) :: st.withs)
              handlers;
            continue
              {
                scope with
                capabilities =
                  List.map (fun (h : Typed.expression) -> h.type_) handlers
                  @ scope.capabilities;
              }
              (Typed.With handlers)
        | Binding (p, value) ->
            let value = infer st scope value in
            let b = new_bound () in
            let typed, analysed = pattern st b p value.type_ in
            if b.complete then
              coverage st
                [ (p.span, [ analysed ]) ]
                (fun missing ->
                  report st.env p.span
                    (sprintf "binding does not cover %s; use when or try"
                       missing));
            continue
              { scope with locals = b.bindings @ scope.locals }
              (Typed.Binding (typed, value))
        | Local_equation first ->
            let name = first.value.name.value in
            let rec take equations = function
              | { value = Local_equation equation; _ } :: rest
                when equation.value.name.value = name ->
                  take (equation :: equations) rest
              | rest -> (List.rev equations, rest)
            in
            let equations, rest = take [ first ] rest in
            let type_ = T.fresh () in
            let scope = { scope with locals = (name, type_) :: scope.locals } in
            let typed =
              Typed.Local_function (name, clauses st scope equations type_ name)
            in
            let statements, last = go scope rest in
            (typed :: statements, last)
        | Expression value ->
            continue scope (Typed.Expression (check st scope value T.unit)))
  in
  let statements, last = go scope statements in
  node (Typed.Block (statements @ [ Typed.Expression last ])) expected span

let solve st c =
  let type_ = T.zonk c.subject in
  match fst (T.spine type_) with
  | T.Var _ ->
      report st.env c.class_span
        (sprintf "cannot tell which %s instance to use" (T.short c.class_))
  | head -> (
      match instance_problem st c.class_ type_ with
      | Some message -> report st.env c.class_span message
      | None -> (
          match head with
          | _ when T.erroneous type_ -> ()
          | _ when c.class_ = eq_class -> (
              c.evidence :=
                match type_ with
                | T.Rigid variable -> Implicit (eq_class ^ " " ^ variable)
                | _ -> Structural)
          | T.Rigid variable ->
              c.evidence := Implicit (c.class_ ^ " " ^ variable)
          | T.Con id -> c.evidence := Instance { class_ = c.class_; type_ = id }
          | _ -> ()))

let finish st =
  let rec settle () =
    let before = List.length st.fields + List.length st.tries in
    st.fields <- List.filter (fun p -> not (resolve_field st p)) st.fields;
    st.tries <-
      List.filter (fun p -> not (resolve_try st p ~final:false)) st.tries;
    if List.length st.fields + List.length st.tries < before then settle ()
  in
  settle ();
  List.iter
    (fun p ->
      report st.env p.field_span
        (sprintf "cannot tell which record has field %s" p.field);
      T.poison p.result)
    (List.rev st.fields);
  List.iter (fun p -> ignore (resolve_try st p ~final:true)) (List.rev st.tries);
  List.iter
    (fun (type_, span) -> ignore (with_handler st type_ span ~final:true))
    (List.rev st.withs);
  List.iter
    (fun need ->
      if supplied st need.capability need.sources = Some false then
        report_need st need)
    (List.rev st.needs);
  List.iter (solve st) (List.rev st.classes);
  st.fields <- [];
  st.tries <- [];
  st.withs <- [];
  st.needs <- [];
  st.classes <- []

let entry_name = function
  | Capability capability -> capability
  | Class (class_, variable) -> class_ ^ " " ^ variable

let checked g env context check =
  let st =
    {
      g;
      env;
      context;
      fields = [];
      classes = [];
      tries = [];
      withs = [];
      needs = [];
    }
  in
  let result = check st in
  finish st;
  result

let no_scope = { locals = []; capabilities = []; return = None }

let check_module g (env : Resolve.env) : Typed.module_ =
  let here = env.module_.name in
  let rec walk declarations =
    match declarations with
    | [] -> []
    | (declaration : declaration) :: rest -> (
        let keep typed rest = typed :: walk rest in
        match declaration.value with
        | Signature signature -> (
            let name = signature.value.subject.value in
            let rec take equations = function
              | { value = Equation equation; _ } :: rest
                when equation.value.name.value = name ->
                  take (equation :: equations) rest
              | rest -> (List.rev equations, rest)
            in
            let equations, rest = take [] rest in
            match Hashtbl.find_opt g.values (qualify env name) with
            | Some (Function scheme) ->
                let classes, capabilities =
                  List.partition_map
                    (function
                      | Class (class_, variable) -> Left (class_, variable)
                      | Capability capability -> Right capability)
                    scheme.context
                in
                let clauses =
                  if equations = [] then []
                  else
                    checked g env classes (fun st ->
                        clauses st
                          {
                            no_scope with
                            capabilities =
                              List.map (fun id -> T.Con id) capabilities;
                          }
                          equations scheme.type_ name)
                in
                keep
                  (Typed.Function
                     {
                       name = qualify env name;
                       implicits = List.map entry_name scheme.context;
                       clauses;
                     })
                  rest
            | _ -> walk rest)
        | Test { description; body } ->
            keep
              (Typed.Test
                 {
                   description = description.value;
                   body =
                     checked g env [] (fun st -> check st no_scope body T.bool);
                 })
              rest
        | Class { name; parameter; methods } ->
            let class_ = qualify env name.value in
            let defaults =
              List.filter_map
                (fun ((signature : signature), equations) ->
                  let method_ = signature.value.subject.value in
                  match Hashtbl.find_opt g.values (qualify env method_) with
                  | Some (Method { scheme; _ }) when equations <> [] ->
                      Some
                        ( method_,
                          checked g env
                            [ (class_, parameter.value) ]
                            (fun st ->
                              clauses st no_scope equations scheme.type_ method_)
                        )
                  | _ -> None)
                methods
            in
            keep
              (Typed.Class
                 {
                   name = class_;
                   methods =
                     List.map
                       (fun ((signature : signature), _) ->
                         signature.value.subject.value)
                       methods;
                   defaults;
                   implicit = class_ ^ " " ^ parameter.value;
                 })
              rest
        | Instance { class_name; equations; _ } -> (
            match Hashtbl.find_opt g.heads (here, declaration.span.start) with
            | None -> walk rest
            | Some (class_, type_id, variables) ->
                let info = Hashtbl.find g.classes class_ in
                let head =
                  T.apply (T.Con type_id) (List.map unique variables)
                in
                let groups = group_equations env equations in
                let methods =
                  List.filter_map
                    (fun (method_, equations) ->
                      Option.map
                        (fun scheme ->
                          let mapping =
                            List.map
                              (fun variable ->
                                ( variable,
                                  if variable = info.parameter then head
                                  else unique variable ))
                              scheme.variables
                          in
                          ( method_,
                            checked g env [] (fun st ->
                                clauses st no_scope equations
                                  (T.substitute mapping scheme.type_)
                                  method_) ))
                        (List.assoc_opt method_ info.methods))
                    groups
                in
                if not env.module_.std then
                  List.iter
                    (fun (method_, _) ->
                      if
                        not
                          (List.mem_assoc method_ groups
                          || List.mem method_ info.defaults)
                      then
                        report env class_name.span
                          (sprintf "instance %s %s has no method %s"
                             (T.short class_) (T.show head) method_))
                    info.methods;
                keep (Typed.Instance { class_; type_ = type_id; methods }) rest)
        | Capability { name; operations } ->
            keep
              (Typed.Capability
                 {
                   name = qualify env name.value;
                   operations =
                     List.map
                       (fun (operation : signature) ->
                         operation.value.subject.value)
                       operations;
                 })
              rest
        | Type { name; _ } ->
            let type_id = qualify env name.value in
            let constructor tag (variant, arguments) fields =
              {
                Typed.constructor = qualify env variant;
                tag;
                arity = List.length arguments;
                fields;
              }
            in
            let constructors =
              match Hashtbl.find_opt g.types type_id with
              | Some { definition = Sum variants; _ } ->
                  List.mapi
                    (fun tag variant -> constructor tag variant [])
                    variants
              | Some { definition = Record fields; _ } ->
                  [
                    constructor 0
                      (name.value, List.map snd fields)
                      (List.map fst fields);
                  ]
              | _ -> []
            in
            keep (Typed.Type { name = type_id; constructors }) rest
        | Equation _ -> walk rest)
  in
  { name = here; declarations = walk env.module_.file.declarations }

let check_main g (env : Resolve.env) std_modules =
  List.iter
    (fun (declaration : declaration) ->
      match declaration.value with
      | Signature
          ({ value = { subject = { value = "main"; span }; _ }; _ } as signature)
        ->
          (match Hashtbl.find_opt g.values (qualify env "main") with
          | Some (Function { type_; _ })
            when (not (has_error type_))
                 && type_ <> T.Arrow (T.list T.text, T.unit) ->
              report env span "main must have type List Text -> ()"
          | _ -> ());
          List.iter
            (fun (constraint_ : type_) ->
              let names =
                match constraint_.value with
                | Type_name names
                | Type_application ({ value = Type_name names; _ }, _) ->
                    Some names
                | _ -> None
              in
              match Option.map (Resolve.lookup_type env) names with
              | Some (Found { kind = Capability_kind; id; _ })
                when List.mem (module_of id) std_modules ->
                  ()
              | Some (Found { kind = Capability_kind | Class_kind; _ }) ->
                  report env constraint_.span
                    (sprintf
                       "main may only require standard capabilities, not %s"
                       (match names with
                       | Some names -> dotted names
                       | None -> ""))
              | _ -> ())
            signature.value.context
      | _ -> ())
    env.module_.file.declarations

type result = {
  files : (string * string * (Span.t * string) list) list;
  modules : Typed.module_ list;
  envs : Resolve.env list;
}

let program ?std ?packages ?buffer root_path root_source =
  let envs = Resolve.program ?std ?packages ?buffer root_path root_source in
  let g =
    {
      types = Hashtbl.create 64;
      constructors = Hashtbl.create 64;
      values = Hashtbl.create 64;
      capabilities = Hashtbl.create 16;
      classes = Hashtbl.create 16;
      instances = Hashtbl.create 16;
      heads = Hashtbl.create 16;
      no_eq = Hashtbl.create 16;
    }
  in
  List.iter (register_types g) envs;
  List.iter (register_definitions g) envs;
  Hashtbl.iter (fun _ (data : data) -> ignore (default_kind data.kind)) g.types;
  List.iter (register g) envs;
  List.iter (register_signatures g) envs;
  List.iter (register_instances g) envs;
  find_no_eq g;
  let modules = List.map (check_module g) envs in
  let std_modules =
    List.filter_map
      (fun (env : Resolve.env) ->
        if env.module_.std then Some env.module_.name else None)
      envs
  in
  check_main g (List.hd envs) std_modules;
  { files = Resolve.errors envs; modules; envs }
