open Ast
module T = Types
open Globals
open Kinds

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
          List.iter
            (fun (operation : signature) ->
              first g.signatures
                (qualify env name.value ^ "." ^ operation.value.subject.value)
                (env.module_.path, operation))
            operations;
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
          List.iter
            (fun ((signature : signature), _) ->
              first g.signatures
                (qualify env signature.value.subject.value)
                (env.module_.path, signature))
            methods;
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
          let id = qualify env signature.value.subject.value in
          first g.values id (Function (scheme_of g env signature));
          first g.signatures id (env.module_.path, signature)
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
