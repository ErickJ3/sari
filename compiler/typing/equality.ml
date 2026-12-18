module T = Types
open Globals
open State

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

(* Two trees with the same entries can differ in shape, so the standard
   Dict and Set have no Eq and name the function that compares entries. *)
let std_no_eq =
  [
    ( "Dict",
      "Dict.Dict",
      "a Dict",
      "use Dict.equal to compare entries, or Dict.equal_by when the values \
       have no Eq" );
    ("Set", "Set.Set", "a Set", "use Set.equal to compare elements");
  ]

(* A type is in [g.no_eq] when it is the standard Dict or Set, or a field or
   variant holds a function, a handler or such a type anywhere other than
   through the type's own parameters. Its failure names the first part in
   declaration order that fails once every failing type is known, so every
   type is checked again until no failure changes. *)
let find_no_eq (g : globals) ~std_modules =
  let seeded =
    List.filter_map
      (fun (module_, id, noun, reason) ->
        if List.mem module_ std_modules then (
          Hashtbl.replace g.no_eq id { reason = Some reason; noun };
          Some id)
        else None)
      std_no_eq
  in
  let changed = ref true in
  while !changed do
    changed := false;
    Hashtbl.iter
      (fun id data ->
        if not (List.mem id seeded) then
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
          | Some failure when Hashtbl.find_opt g.no_eq id <> Some failure ->
              Hashtbl.replace g.no_eq id failure;
              changed := true
          | _ -> ())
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
