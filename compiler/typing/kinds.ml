open Ast
module T = Types
open Globals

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
      | Found { kind = Interface.Type_kind | Interface.Capability_kind; id; _ }
        ->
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
  let seen = ref [] in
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
              if arguments <> [] then (
                report env constraint_.span
                  (sprintf "capability %s takes no type arguments"
                     (dotted names));
                None)
              else if List.mem id !seen then (
                report env head.span
                  (sprintf "duplicate capability %s in the context of %s"
                     (T.short id) signature.value.subject.value);
                None)
              else (
                seen := id :: !seen;
                Some
                  (Capability
                     {
                       capability = id;
                       span = head.span;
                       needed = false;
                       callers = [];
                     }))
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
