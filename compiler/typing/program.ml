open Ast
module T = Types
open Globals
open Kinds
open Register
open State
open Equality
open Infer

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
  List.iter (resolve_need st) (List.rev st.needs);
  List.iter (solve st) (List.rev st.classes);
  st.fields <- [];
  st.tries <- [];
  st.withs <- [];
  st.needs <- [];
  st.classes <- []

let entry_name = function
  | Capability entry -> entry.capability
  | Class (class_, variable) -> class_ ^ " " ^ variable

let checked names g env context check =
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
      names;
    }
  in
  let result = check st in
  finish st;
  result

let declare_names g env names type_id definition =
  let declare (name : name) type_ =
    names := (name.span, name.value, type_) :: !names
  in
  match (definition, Hashtbl.find_opt g.types type_id) with
  | Variants variants, Some { definition = Sum _; parameters; _ } ->
      let result =
        T.apply (T.Con type_id) (List.map (fun p -> T.Rigid p) parameters)
      in
      List.iter
        (fun ((variant : name), _) ->
          match Hashtbl.find_opt g.constructors (qualify env variant.value) with
          | Some { arguments; _ } -> declare variant (arrows arguments result)
          | None -> ())
        variants
  | Fields fields, Some { definition = Record types; _ } ->
      List.iter
        (fun ((field : name), _) ->
          Option.iter (declare field) (List.assoc_opt field.value types))
        fields
  | _ -> ()

let no_scope =
  { locals = []; capabilities = []; return = None; returns = []; owner = None }

let collect_requirements requirements (env : Resolve.env)
    (signature : signature) (equations : equation list) entries =
  let invalid =
    match List.rev equations with
    | [] -> true
    | last :: _ ->
        let inside (span : Span.t) =
          signature.span.start <= span.start && span.start < last.span.stop
        in
        List.exists inside env.unchecked_names
        || List.exists
             (fun (d : Diagnostic.t) -> inside d.span)
             !(env.module_.errors)
  in
  let name = signature.value.subject.value in
  List.iter
    (fun entry ->
      if invalid then entry.needed <- true;
      requirements := (env, name, entry) :: !requirements)
    entries

let check_requirements requirements =
  let pending = Queue.create () in
  List.iter
    (fun (_, _, entry) -> if entry.needed then Queue.add entry pending)
    requirements;
  while not (Queue.is_empty pending) do
    let entry = Queue.take pending in
    List.iter
      (fun caller ->
        if not caller.needed then (
          caller.needed <- true;
          Queue.add caller pending))
      entry.callers
  done;
  List.iter
    (fun (env, name, entry) ->
      if not entry.needed then
        report env entry.span
          (sprintf "unused capability %s in the context of %s"
             (T.short entry.capability) name))
    requirements

let check_module g requirements (env : Resolve.env) : Typed.module_ =
  let here = env.module_.name in
  let foreign = ref [] in
  let binding trust signature symbol type_ =
    if env.module_.origin <> User then
      Option.iter
        (fun item -> foreign := item :: !foreign)
        (Foreign_binding.check ~types:g.types env trust signature symbol type_)
  in
  let names = ref [] in
  let checked g env context check = checked names g env context check in
  let rec walk declarations =
    match declarations with
    | [] -> []
    | (declaration : declaration) :: rest -> (
        let keep typed rest = typed :: walk rest in
        match declaration.value with
        | Signature
            ({ value = { symbol = Some symbol; subject; _ }; _ } as signature)
          ->
            (match Hashtbl.find_opt g.values (qualify env subject.value) with
            | Some (Function scheme) ->
                binding Trusted_pure signature symbol scheme.type_
            | _ -> ());
            walk rest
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
                              List.map
                                (fun entry -> Incoming entry)
                                capabilities;
                            owner = Some signature;
                          }
                          ~signature:(qualify env name) equations scheme.type_
                          name)
                in
                if capabilities <> [] then
                  collect_requirements requirements env signature equations
                    capabilities;
                keep
                  (Typed.Function
                     {
                       name = qualify env name;
                       implicits = List.map entry_name scheme.context;
                       clauses;
                       type_ = scheme.type_;
                     })
                  rest
            | _ -> walk rest)
        | Test { description; body } ->
            keep
              (Typed.Test
                 {
                   description = description.value;
                   span = description.span;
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
                              clauses st no_scope
                                ~signature:(qualify env method_) equations
                                scheme.type_ method_) )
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
                                clauses st no_scope
                                  ~signature:(module_of class_ ^ "." ^ method_)
                                  equations
                                  (T.substitute mapping scheme.type_)
                                  method_) ))
                        (List.assoc_opt method_ info.methods))
                    groups
                in
                if env.module_.origin <> Standard then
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
            let id = qualify env name.value in
            if foreign_operations operations then
              List.iter
                (fun (operation : signature) ->
                  let schemes = Hashtbl.find g.capabilities id in
                  match
                    ( operation.value.symbol,
                      List.assoc_opt operation.value.subject.value schemes )
                  with
                  | Some symbol, Some scheme ->
                      binding (Operation id) operation symbol scheme.type_
                  | _ -> ())
                operations;
            keep
              (Typed.Capability
                 {
                   name = id;
                   operations =
                     List.map
                       (fun (operation : signature) ->
                         operation.value.subject.value)
                       operations;
                 })
              rest
        | Type { name; definition; _ } ->
            let type_id = qualify env name.value in
            declare_names g env names type_id definition;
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
  let declarations = walk env.module_.file.declarations in
  { name = here; declarations; foreign = List.rev !foreign; names = !names }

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
                 && type_ <> T.Arrow (T.list T.text, T.unit)
                 && type_ <> T.Arrow (T.list T.text, T.int) ->
              report env span
                "main must have type List Text -> () or List Text -> Int"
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
  files : (string * string * Diagnostic.t list) list;
  modules : Typed.module_ list;
  envs : Resolve.env list;
}

let check_program ~entry roots envs =
  Timings.measure "typing" @@ fun () ->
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
      signatures = Hashtbl.create 64;
    }
  in
  List.iter (register_types g) envs;
  List.iter (register_definitions g) envs;
  Hashtbl.iter (fun _ (data : data) -> ignore (default_kind data.kind)) g.types;
  List.iter (register g) envs;
  List.iter (register_signatures g) envs;
  List.iter (register_instances g) envs;
  let std_modules =
    List.filter_map
      (fun (env : Resolve.env) ->
        if env.module_.origin = Standard then Some env.module_.name else None)
      envs
  in
  find_no_eq g ~std_modules;
  List.iteri
    (fun index (path, _) ->
      if entry path then check_main g (List.nth envs index) std_modules)
    roots;
  let requirements = ref [] in
  let modules = List.map (check_module g requirements) envs in
  check_requirements !requirements;
  { files = Resolve.errors envs; modules; envs }

let providers roots =
  check_program ~entry:(fun _ -> false) [] (Resolve.providers roots)

let package ?std ?packages ?buffer ?root ~entry roots =
  let envs =
    Timings.measure "loading" (fun () ->
        Resolve.program ?std ?packages ?buffer ?root roots)
  in
  check_program ~entry roots envs

let program ?std ?packages ?buffer ?root ?(entry = true) root_path root_source =
  package ?std ?packages ?buffer ?root
    ~entry:(fun _ -> entry)
    [ (root_path, root_source) ]

let module_of = Globals.module_of
