open Ast

type kind = Type_kind | Capability_kind | Class_kind

type type_level = {
  kind : kind;
  members : string list;
  id : string;
  span : Span.t;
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
  file : file;
  origin : origin;
  errors : Diagnostic.t list ref;
  (* Each use of a local name, with the span of the binding it resolves to. *)
  local_uses : (Span.t * Span.t) list ref;
  interface : interface;
  mutable imports : (import * module_ option) list;
  mutable std_imports : (import * module_ option) list;
}

let error ?(related = []) (module_ : module_) span message =
  module_.errors :=
    { (Diagnostic.make span message) with related } :: !(module_.errors)

let duplicate (module_ : module_) span name ~first =
  error module_ span
    ("duplicate declaration of " ^ name)
    ~related:
      [ { path = module_.path; span = first; message = "first declared here" } ]

let last names = List.nth names (List.length names - 1)

let init names =
  List.filteri (fun index _ -> index < List.length names - 1) names

let declare module_ table name (span : Span.t) value ~span_of =
  match Hashtbl.find_opt table name with
  | Some existing -> duplicate module_ span name ~first:(span_of existing)
  | None -> Hashtbl.add table name value

let distinct module_ (names : name list) =
  ignore
    (List.fold_left
       (fun seen (name : name) ->
         match
           List.find_opt (fun (first : name) -> first.value = name.value) seen
         with
         | Some first ->
             duplicate module_ name.span name.value ~first:first.span;
             seen
         | None -> name :: seen)
       [] names)

let rec equations_named name = function
  | { value = Equation equation; _ } :: rest
    when equation.value.name.value = name ->
      equations_named name rest
  | rest -> rest

let rec pair_signatures module_ declarations =
  let values = module_.interface.values in
  match declarations with
  | { value = Signature signature; _ } :: rest ->
      let subject = signature.value.subject in
      let after =
        if signature.value.symbol = None then equations_named subject.value rest
        else rest
      in
      (match Hashtbl.find_opt values subject.value with
      | Some first -> duplicate module_ subject.span subject.value ~first
      | None ->
          Hashtbl.add values subject.value subject.span;
          if
            after == rest
            && signature.value.symbol = None
            && module_.origin <> Standard
          then
            error module_ subject.span
              ("signature of " ^ subject.value ^ " has no equations"));
      pair_signatures module_ after
  | { value = Equation equation; _ } :: rest ->
      let name = equation.value.name in
      (match Hashtbl.find_opt values name.value with
      | Some first -> duplicate module_ name.span name.value ~first
      | None ->
          Hashtbl.add values name.value name.span;
          error module_ name.span
            ("equations of " ^ name.value ^ " have no signature"));
      pair_signatures module_ (equations_named name.value rest)
  | _ :: rest -> pair_signatures module_ rest
  | [] -> ()

let check_origin module_ (declaration : declaration) =
  let deny () =
    let start = declaration.span.start in
    error module_
      { start; stop = start + String.length "foreign" }
      "foreign declarations are only allowed in the bundled standard library"
  in
  match declaration.value with
  | Signature { value = { symbol = Some _; _ }; _ } when module_.origin = User
    ->
      deny ()
  | Capability { name; operations } when foreign_operations operations -> (
      match module_.origin with
      | User -> deny ()
      | Standard ->
          error module_ name.span
            ("foreign capability " ^ name.value
           ^ " is only allowed in a private provider")
      | Private -> ())
  | Instance { class_name; _ } when module_.origin = Private ->
      error module_ class_name.span
        "a private provider cannot declare instances"
  | _ -> ()

let build_interface module_ =
  let { values; constructors; types; fields; _ } = module_.interface in
  let declare_type (name : name) kind members =
    declare module_ types name.value name.span
      { kind; members; id = module_.name ^ "." ^ name.value; span = name.span }
      ~span_of:(fun (level : type_level) -> level.span)
  in
  List.iter
    (fun declaration ->
      check_origin module_ declaration;
      match declaration.value with
      | Type { name; definition; _ } -> (
          declare_type name Type_kind [];
          match definition with
          | Variants variants ->
              List.iter
                (fun ((variant : name), _) ->
                  declare module_ constructors variant.value variant.span
                    variant.span ~span_of:Fun.id)
                variants
          | Fields record ->
              declare module_ constructors name.value name.span name.span
                ~span_of:Fun.id;
              distinct module_ (List.map fst record);
              List.iter
                (fun ((field : name), _) ->
                  Hashtbl.replace fields field.value ())
                record
          | Primitive -> ())
      | Capability { name; operations } ->
          let operations =
            List.map
              (fun (operation : signature) -> operation.value.subject)
              operations
          in
          distinct module_ operations;
          declare_type name Capability_kind
            (List.map (fun (operation : name) -> operation.value) operations)
      | Class { name; methods; _ } ->
          let methods =
            List.map
              (fun ((signature : signature), _) -> signature.value.subject)
              methods
          in
          declare_type name Class_kind
            (List.map (fun (method_ : name) -> method_.value) methods);
          List.iter
            (fun (method_ : name) ->
              declare module_ values method_.value method_.span method_.span
                ~span_of:Fun.id)
            methods
      | Instance _ | Signature _ | Equation _ | Test _ -> ())
    module_.file.declarations;
  pair_signatures module_ module_.file.declarations;
  let own_name = last (String.split_on_char '.' module_.name) in
  match Hashtbl.find_opt types own_name with
  | Some { kind = Capability_kind; span = capability_span; _ } ->
      List.iter
        (fun declaration ->
          match declaration.value with
          | Capability { name; operations } when name.span = capability_span ->
              List.iter
                (fun (operation : signature) ->
                  let operation = operation.value.subject in
                  Option.iter
                    (fun span ->
                      error module_ span
                        ("duplicate declaration of " ^ operation.value)
                        ~related:
                          [
                            {
                              path = module_.path;
                              span = operation.span;
                              message = "the capability declares it here";
                            };
                          ])
                    (Hashtbl.find_opt values operation.value))
                operations
          | _ -> ())
        module_.file.declarations
  | _ -> ()
