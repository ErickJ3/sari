open Ast
open Interface
open Loader

type import_entry = {
  import_name : string;
  module_last : string;
  target : interface option;
  span : Span.t;
  mutable used : bool;
}

type binding = { name : string; span : Span.t; mutable used : bool }

type env = {
  module_ : module_;
  imports : import_entry list;
  recovery : import_entry list;
  prelude : interface option;
  all_fields : (string, bool) Hashtbl.t;
  std_names : string list;
  mutable unchecked_names : Span.t list;
}

(* [Unchecked] is a name reached through a module that could not be loaded:
   its error is already reported at the [use]. *)
type 'a found = Found of 'a | Missing | Ambiguous | Unchecked
type position = In_type | In_context | Instance_head | Handler_head

let report ?related env span message = error ?related env.module_ span message

let import_named imports name =
  List.find_opt (fun entry -> entry.import_name = name) imports

let with_recovery env lookup =
  match lookup env.imports with
  | Missing when env.recovery <> [] -> lookup env.recovery
  | result -> result

let in_import (entry : import_entry) find =
  let found =
    match entry.target with
    | None -> Unchecked
    | Some interface -> (
        match find interface with Some x -> Found x | None -> Missing)
  in
  if found <> Missing then entry.used <- true;
  found

let first_found candidates =
  match List.filter (function Missing -> false | _ -> true) candidates with
  | found :: _ -> found
  | [] -> Missing

(* A qualifier "P.M" may name module P.M itself or the declaration M of module
   P; when both exist the name is ambiguous. *)
let either pun declared =
  match (pun, declared) with
  | Found _, Found _ -> Ambiguous
  | Missing, other | other, Missing -> other
  | found, _ -> found

let lookup_type_in env names imports =
  let type_in name interface = Hashtbl.find_opt interface.types name in
  let pun entry = in_import entry (type_in entry.module_last) in
  match names with
  | [ name ] ->
      first_found
        [
          (match type_in name env.module_.interface with
          | Some found -> Found found
          | None -> Missing);
          (match import_named imports name with
          | Some entry -> pun entry
          | None -> Missing);
          (match Option.bind env.prelude (type_in name) with
          | Some found -> Found found
          | None -> Missing);
        ]
  | _ ->
      either
        (match import_named imports (dotted names) with
        | Some entry -> pun entry
        | None -> Missing)
        (match import_named imports (dotted (init names)) with
        | Some entry -> in_import entry (type_in (last names))
        | None -> Missing)

let lookup_type env names = with_recovery env (lookup_type_in env names)

type member =
  | Member of string
  | Operation of { capability : string; operation : string }

let operation_of name kind_name interface =
  match Hashtbl.find_opt interface.types kind_name with
  | Some { kind = Capability_kind; members; id; _ } when List.mem name members
    ->
      Some (Operation { capability = id; operation = name })
  | _ -> None

(* The module that declares a bare value or constructor. *)
let owner_of env table name =
  if Hashtbl.mem (table env.module_.interface) name then Some env.module_.name
  else
    match env.prelude with
    | Some prelude when Hashtbl.mem (table prelude) name -> Some prelude.owner
    | _ -> None

let local_or_prelude env table name = owner_of env table name <> None
let is_upper = Std_names.is_upper

let lookup_member_in env qualifiers member imports =
  let in_module entry =
    in_import entry (fun interface ->
        let member_of table =
          if Hashtbl.mem table member then Some (Member interface.owner)
          else None
        in
        if is_upper member then member_of interface.constructors
        else
          match member_of interface.values with
          | Some found -> Some found
          | None -> operation_of member entry.module_last interface)
  in
  let rec longest prefix =
    match prefix with
    | [] -> None
    | _ -> (
        match import_named imports (dotted prefix) with
        | Some entry -> Some (entry, List.length prefix)
        | None -> longest (init prefix))
  in
  match longest qualifiers with
  | Some (entry, length) when length = List.length qualifiers -> in_module entry
  | Some (entry, length) when length = List.length qualifiers - 1 ->
      if is_upper member then Missing
      else in_import entry (operation_of member (last qualifiers))
  | Some _ -> Missing
  | None -> (
      match qualifiers with
      | [ capability ] when not (is_upper member) -> (
          let own = env.module_.interface in
          match operation_of member capability own with
          | Some found -> Found found
          | None when Hashtbl.mem own.types capability -> Missing
          | None -> (
              match
                Option.bind env.prelude (operation_of member capability)
              with
              | Some found -> Found found
              | None -> Missing))
      | _ -> Missing)

let lookup_member env qualifiers member =
  with_recovery env (lookup_member_in env qualifiers member)

(* The local declaration that keeps a qualified name from reaching the standard
   module of the same name, when no [use] of the module writes that name. *)
let shadowing env names =
  let first = List.hd names in
  let written ({ module_name; alias }, _) =
    alias = None && dotted module_name.value = first
  in
  if
    List.mem first env.std_names
    && not (List.exists written env.module_.imports)
  then Hashtbl.find_opt env.module_.interface.types first
  else None

let report_shadowed env span names (local : type_level) =
  let first = List.hd names in
  report env span
    ("the local " ^ first ^ " has no " ^ dotted (List.tl names))
    ~related:
      [
        {
          path = env.module_.path;
          span = local.span;
          message =
            first ^ " is declared here; an alias such as `use " ^ first
            ^ " as Std" ^ first ^ "` reaches the standard module " ^ first;
        };
      ]

let qualified env qualifiers member span =
  let names = qualifiers @ [ member ] in
  let name = dotted names in
  match lookup_member env qualifiers member with
  | Found _ -> ()
  | Unchecked -> env.unchecked_names <- span :: env.unchecked_names
  | Ambiguous -> report env span ("ambiguous name " ^ name)
  | Missing -> (
      match shadowing env names with
      | Some local -> report_shadowed env span names local
      | None ->
          report env span
            ((if is_upper member then "unknown constructor "
              else "unknown name ")
            ^ name))

let constructor env names span =
  match names with
  | [ name ] ->
      if not (local_or_prelude env (fun i -> i.constructors) name) then
        report env span ("unknown constructor " ^ name)
  | _ -> qualified env (init names) (last names) span

let type_name env position names span =
  let name = dotted names in
  let unknown =
    match position with
    | In_type -> "unknown type "
    | In_context -> "unknown capability or class "
    | Instance_head -> "unknown class "
    | Handler_head -> "unknown capability "
  in
  match lookup_type env names with
  | Unchecked ->
      env.unchecked_names <- span :: env.unchecked_names;
      None
  | Missing ->
      (match (names, shadowing env names) with
      | _ :: _ :: _, Some local -> report_shadowed env span names local
      | _ -> report env span (unknown ^ name));
      None
  | Ambiguous ->
      report env span ("ambiguous name " ^ name);
      None
  | Found found -> (
      let wrong =
        match (position, found.kind) with
        | In_type, Class_kind -> Some " is a class, not a type"
        | In_context, Type_kind -> Some " is a type, not a capability or class"
        | Instance_head, (Type_kind | Capability_kind) -> Some " is not a class"
        | Handler_head, (Type_kind | Class_kind) -> Some " is not a capability"
        | _ -> None
      in
      match wrong with
      | Some message ->
          report env span (name ^ message);
          None
      | None -> Some found)

(* [variables] lists the type variables in scope, or is [None] where a
   signature binds every type variable it mentions. *)
let rec type_ env variables (type_node : type_) =
  match type_node.value with
  | Type_name names -> ignore (type_name env In_type names type_node.span)
  | Type_variable name -> (
      match variables with
      | Some variables when not (List.mem name variables) ->
          report env type_node.span ("unknown type variable " ^ name)
      | _ -> ())
  | Type_application (head, arguments) ->
      List.iter (type_ env variables) (head :: arguments)
  | Function_type (argument, result) ->
      type_ env variables argument;
      type_ env variables result
  | Unit_type -> ()
  | Tuple_type types -> List.iter (type_ env variables) types

let signature env (signature : signature) =
  List.iter
    (fun (constraint_ : type_) ->
      let head, arguments =
        match constraint_.value with
        | Type_application (head, arguments) -> (head, arguments)
        | _ -> (constraint_, [])
      in
      (match head.value with
      | Type_name names -> ignore (type_name env In_context names head.span)
      | _ -> type_ env None head);
      List.iter (type_ env None) arguments)
    signature.value.context;
  type_ env None signature.value.signature_type

let field env name span =
  if Hashtbl.find_opt env.all_fields name <> Some true then
    report env span ("unknown field " ^ name)

let rec bind env (pattern : pattern) bound =
  match pattern.value with
  | Wildcard | Int_pattern _ | Text_pattern _ | Unit_pattern -> bound
  | Variable_pattern name -> (
      match List.find_opt (fun binding -> binding.name = name) bound with
      | Some first ->
          duplicate env.module_ pattern.span name ~first:first.span;
          bound
      | None -> { name; span = pattern.span; used = false } :: bound)
  | Constructor_pattern (names, arguments) ->
      constructor env names.value names.span;
      bind_all env arguments bound
  | Tuple_pattern patterns -> bind_all env patterns bound
  | List_pattern (patterns, tail) ->
      bind_all env (patterns @ Option.to_list tail) bound

and bind_all env patterns bound =
  List.fold_left (fun bound pattern -> bind env pattern bound) bound patterns

let unused env bindings =
  List.iter
    (fun binding ->
      if (not binding.used) && binding.name.[0] <> '_' then
        report env binding.span ("unused name " ^ binding.name))
    bindings

let variable env locals name span =
  match List.find_opt (fun binding -> binding.name = name) locals with
  | Some binding ->
      binding.used <- true;
      env.module_.local_uses :=
        (span, binding.span) :: !(env.module_.local_uses)
  | None ->
      if not (local_or_prelude env (fun i -> i.values) name) then
        report env span ("unknown name " ^ name)

let qualifiers_of = Std_names.qualifiers_of

let rec expression env locals (node : expression) =
  let recurse = expression env locals in
  match node.value with
  | Variable name -> variable env locals name node.span
  | Constructor name -> constructor env [ name ] node.span
  | Int _ | Float _ | Unit -> ()
  | Text parts ->
      List.iter
        (function Literal _ -> () | Interpolation part -> recurse part)
        parts
  | Field_function name -> field env name node.span
  | Tuple items -> List.iter recurse items
  | List_literal (items, tail) -> List.iter recurse (items @ Option.to_list tail)
  | Access (target, member) -> (
      match qualifiers_of target with
      | Some qualifiers -> qualified env qualifiers member.value node.span
      | None ->
          recurse target;
          field env member.value member.span)
  | Application (callee, arguments) -> List.iter recurse (callee :: arguments)
  | Try operand | Not operand -> recurse operand
  | Binary (_, left, right) ->
      recurse left;
      recurse right
  | Update (target, updates) ->
      recurse target;
      List.iter
        (fun ((name : name), value) ->
          field env name.value name.span;
          recurse value)
        updates
  | When (subject, branches) ->
      recurse subject;
      List.iter
        (fun (pattern, body) -> scoped env locals [ pattern ] body)
        branches
  | If (condition, then_branch, else_branch) ->
      List.iter recurse [ condition; then_branch; else_branch ]
  | Lambda (parameters, body) -> scoped env locals parameters body
  | Handler (names, equations) ->
      members env Handler_head names equations "operation";
      List.iter (equation env locals) equations
  | Block statements -> block env locals statements

and scoped env locals patterns body =
  let bound = List.fold_left (fun bound p -> bind env p bound) [] patterns in
  expression env (bound @ locals) body;
  unused env bound

and equation env locals (equation : equation) =
  scoped env locals equation.value.parameters equation.value.body

and members env position (names : path) equations what =
  match type_name env position names.value names.span with
  | Some { members; _ } ->
      List.iter
        (fun (equation : equation) ->
          let name = equation.value.name in
          if not (List.mem name.value members) then
            report env name.span
              (dotted names.value ^ " has no " ^ what ^ " " ^ name.value))
        equations
  | None -> ()

and block env locals statements =
  let rec go frame = function
    | [] -> frame
    | (statement : statement) :: rest -> (
        let scope = frame @ locals in
        match statement.value with
        | With handlers ->
            List.iter (expression env scope) handlers;
            go frame rest
        | Expression value ->
            expression env scope value;
            go frame rest
        | Binding (pattern, value) ->
            expression env scope value;
            go (bind env pattern frame) rest
        | Local_equation first ->
            let name = first.value.name in
            let rec group equations = function
              | { value = Local_equation equation; _ } :: rest
                when equation.value.name.value = name.value ->
                  group (equation :: equations) rest
              | rest -> (List.rev equations, rest)
            in
            let equations, rest = group [] (statement :: rest) in
            let self = { name = name.value; span = name.span; used = false } in
            List.iter (equation env (self :: scope)) equations;
            let pattern =
              { value = Variable_pattern name.value; span = name.span }
            in
            go (bind env pattern frame) rest)
  in
  unused env (go [] statements)

let declaration env (declaration : declaration) =
  match declaration.value with
  | Type { name; parameters; definition } -> (
      distinct env.module_ parameters;
      let variables =
        Some (List.map (fun (parameter : name) -> parameter.value) parameters)
      in
      match definition with
      | Variants variants ->
          List.iter
            (fun (_, arguments) -> List.iter (type_ env variables) arguments)
            variants
      | Fields fields ->
          List.iter (fun (_, field) -> type_ env variables field) fields
      | Primitive ->
          if env.module_.origin <> Standard then
            report env name.span ("type " ^ name.value ^ " has no definition"))
  | Capability { operations; _ } -> List.iter (signature env) operations
  | Class { name; methods; _ } ->
      let method_names =
        List.map
          (fun ((method_ : signature), _) -> method_.value.subject.value)
          methods
      in
      List.iter
        (fun (method_, defaults) ->
          signature env method_;
          List.iter
            (fun (default : equation) ->
              let default_name = default.value.name in
              if not (List.mem default_name.value method_names) then
                report env default_name.span
                  (name.value ^ " has no method " ^ default_name.value);
              equation env [] default)
            defaults)
        methods
  | Instance { class_name; instance_type; equations } ->
      members env Instance_head class_name equations "method";
      type_ env None instance_type;
      List.iter (equation env []) equations
  | Signature method_ -> signature env method_
  | Equation method_ -> equation env [] method_
  | Test { body; _ } -> expression env [] body

let import_entry ~used ({ module_name; alias }, target) =
  let import_name, span =
    match alias with
    | Some alias -> (alias.value, alias.span)
    | None -> (dotted module_name.value, module_name.span)
  in
  {
    import_name;
    module_last = last module_name.value;
    target = Option.map (fun target -> target.interface) target;
    span;
    used;
  }

let resolve ~prelude ~all_fields ~std_names module_ =
  let add (entries, recovery) ((import, _) as loaded) =
    let entry = import_entry ~used:false loaded in
    let name = entry.import_name in
    let first =
      match List.find_opt (fun entry -> entry.import_name = name) entries with
      | Some entry -> Some entry.span
      | None ->
          Option.map
            (fun (level : type_level) -> level.span)
            (Hashtbl.find_opt module_.interface.types name)
    in
    match (Std_names.reserved_alias std_names import, first) with
    | Some reserved, _ ->
        error module_ entry.span
          (if reserved = name then name ^ " is a standard module"
           else name ^ " is reserved by the standard module " ^ reserved);
        (entries, entry :: recovery)
    | None, Some first ->
        duplicate module_ entry.span name ~first;
        (entries, recovery)
    | None, None -> (entry :: entries, recovery)
  in
  let explicit, recovery = List.fold_left add ([], []) module_.imports in
  let imports =
    explicit @ List.map (import_entry ~used:true) module_.std_imports
  in
  let prelude = if module_ == prelude then None else Some prelude.interface in
  let env =
    {
      module_;
      imports;
      recovery;
      prelude;
      all_fields;
      std_names;
      unchecked_names = [];
    }
  in
  List.iter (declaration env) module_.file.declarations;
  List.iter
    (fun (entry : import_entry) ->
      if (not entry.used) && entry.target <> None then
        report env entry.span ("unused import " ^ entry.import_name))
    imports;
  env

(* Loads the program and resolves its names. The modules of the roots come
   first, in their order, the others follow, the standard ones included. *)
let resolve_roots ~std ~packages ~buffer ~root roots =
  let prelude, modules = load ~std ~packages ~buffer ~root roots in
  List.iter build_interface modules;
  let reach root =
    let reached = Hashtbl.create 64 in
    let rec visit module_ =
      if not (Hashtbl.mem reached module_.path) then begin
        Hashtbl.add reached module_.path ();
        List.iter
          (fun (_, target) -> Option.iter visit target)
          (module_.imports @ module_.std_imports)
      end
    in
    visit prelude;
    visit root;
    reached
  in
  let programs =
    List.take (List.length roots) modules
    |> List.mapi (fun index root ->
        let reached = reach root and declared = Hashtbl.create 64 in
        List.iter
          (fun module_ ->
            if Hashtbl.mem reached module_.path then
              Hashtbl.iter
                (fun name () -> Hashtbl.replace declared name ())
                module_.interface.fields)
          modules;
        (index, reached, declared))
  in
  let memo = Hashtbl.create 4 in
  let all_fields module_ =
    let holding =
      List.filter
        (fun (_, reached, _) -> Hashtbl.mem reached module_.path)
        programs
    in
    let key = List.map (fun (index, _, _) -> index) holding in
    match Hashtbl.find_opt memo key with
    | Some fields -> fields
    | None ->
        let fields = Hashtbl.create 64 in
        List.iter
          (fun (_, _, declared) ->
            Hashtbl.iter
              (fun name () ->
                Hashtbl.replace fields name
                  (List.for_all
                     (fun (_, _, other) -> Hashtbl.mem other name)
                     holding))
              declared)
          holding;
        Hashtbl.add memo key fields;
        fields
  in
  List.map
    (fun module_ ->
      resolve ~prelude ~all_fields:(all_fields module_)
        ~std_names:(List.map fst std) module_)
    modules

let program ?(std = Std_modules.modules) ?(packages = fun _ -> [])
    ?(buffer = fun _ -> None) ?root roots =
  let root =
    match root with
    | Some root -> root
    | None -> Filename.dirname (fst (List.hd roots))
  in
  resolve_roots ~std ~packages ~buffer ~root
    (List.map (fun file -> File file) roots)

let providers roots =
  resolve_roots ~std:Std_modules.modules
    ~packages:(fun _ -> [])
    ~buffer:(fun _ -> None)
    ~root:"." roots

let errors envs =
  List.map
    (fun env ->
      let module_ = env.module_ in
      ( module_.path,
        module_.source,
        List.stable_sort Diagnostic.by_start (List.rev !(module_.errors)) ))
    envs
