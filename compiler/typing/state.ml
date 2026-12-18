open Ast
module T = Types
open Globals
open Register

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
   may not be known yet. [returns] points to the declared type of [return]
   when a signature gives it. [owner] is the signature of the top-level
   function being checked. *)
type scope = {
  locals : (string * T.t) list;
  capabilities : T.t list;
  return : T.t option;
  returns : Diagnostic.related list;
  owner : signature option;
}

type pending_try = {
  operand : T.t;
  operand_span : Span.t;
  return : T.t option;
  yields : T.t;
  try_span : Span.t;
  returns : Diagnostic.related list;
}

type pending_capability = {
  capability : string;
  sources : T.t list;
  need_span : Span.t;
  what : string;
  context_note : Diagnostic.related list;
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
  names : (Span.t * string * T.t) list ref;
}

type bound = { mutable bindings : (string * T.t) list; mutable complete : bool }

let name_type st span name type_ =
  st.names := (span, name, type_) :: !(st.names)

let node kind type_ span = { Typed.kind; type_; span }
let invalid span = node Typed.Invalid T.Error span

let mismatch ?related st span ~expected found =
  let show = T.printer () in
  let expected_text = show expected in
  report ?related st.env span
    (sprintf "expected %s, found %s" expected_text (show found));
  T.poison expected;
  T.poison found

let expect ?related st span ~expected found =
  try
    T.unify expected found;
    true
  with T.Mismatch ->
    mismatch ?related st span ~expected found;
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
  report st.env need.need_span ~related:need.context_note
    (sprintf "%s needs capability %s, which is not in scope" need.what
       (T.short need.capability))

(* Points to the context of the function's signature, where the capability
   would go, or to the whole signature when it has no context. *)
let context_note st scope capability =
  match scope.owner with
  | None -> []
  | Some signature ->
      let { subject; context; _ } = signature.value in
      let span =
        match (context, List.rev context) with
        | first :: _, last :: _ ->
            { Span.start = first.span.start; stop = last.span.stop }
        | _ -> signature.span
      in
      [
        {
          Diagnostic.path = st.env.module_.path;
          span;
          message =
            sprintf "%s does not list %s in its context" subject.value
              (T.short capability);
        };
      ]

let require st scope capability span what =
  let need =
    {
      capability;
      sources = scope.capabilities;
      need_span = span;
      what;
      context_note = context_note st scope capability;
    }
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
      let member = Interface.last names in
      match Resolve.lookup_member st.env (Interface.init names) member with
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
      let message =
        match (T.spine p.operand, T.spine return) with
        | (T.Con "Prelude.Result", [ _; error ]), (T.Con "Prelude.Result", _) ->
            let error_text = show error in
            sprintf "try cannot pass on error type %s: the function returns %s"
              error_text (show return)
        | _ ->
            let operand = show p.operand in
            let expected_text = show expected in
            sprintf "try on %s needs the function to return %s, found %s"
              operand expected_text (show return)
      in
      report st.env p.try_span ~related:p.returns message;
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
