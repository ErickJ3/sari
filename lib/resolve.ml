open Ast

type kind = Type_kind | Capability_kind | Class_kind
type type_level = { kind : kind; members : string list; id : string }

type interface = {
  owner : string;
  values : (string, Span.t) Hashtbl.t;
  constructors : (string, Span.t) Hashtbl.t;
  types : (string, type_level) Hashtbl.t;
  fields : (string, unit) Hashtbl.t;
}

type module_ = {
  name : string;
  path : string;
  source : string;
  file : file;
  std : bool;
  errors : (Span.t * string) list ref;
  (* Each use of a local name, with the span of the binding it resolves to. *)
  local_uses : (Span.t * Span.t) list ref;
  interface : interface;
  mutable imports : (import * module_ option) list;
}

let error (module_ : module_) span message =
  module_.errors := (span, message) :: !(module_.errors)

let last names = List.nth names (List.length names - 1)

let init names =
  List.filteri (fun index _ -> index < List.length names - 1) names

let std_directory = "<std>"

(* Matched against the directory listing, not with Sys.file_exists, because a
   case-insensitive file system would let Main.voxi answer for main.voxi. *)
let entry directory name =
  try Array.mem name (Sys.readdir directory) with Sys_error _ -> false

(* lstat on directories, so a symbolic link never leads module lookup out of a
   package root. A module file may be a link: build sandboxes link them. *)
let entry_of_kind stat kind directory name =
  entry directory name
  &&
    try (stat (Filename.concat directory name)).Unix.st_kind = kind
    with Unix.Unix_error _ -> false

(* A module file of a package may be a link, but not to a file outside the
   package root. *)
let inside root path =
  try
    String.starts_with
      ~prefix:(Unix.realpath root ^ Filename.dir_sep)
      (Unix.realpath path)
  with Unix.Unix_error _ -> false

(* One key per file, however a path to it is spelled: the real path of the
   deepest part that exists, so a file not saved yet keeps its key once it is. *)
let rec canonical path =
  match Unix.realpath path with
  | real -> real
  | exception Unix.Unix_error _ ->
      let parent = Filename.dirname path in
      if parent = path then path
      else Filename.concat (canonical parent) (Filename.basename path)

let load ~std ~packages ~buffer root_path root_source =
  let root_directory = Filename.dirname root_path in
  let under root relative =
    if root = Filename.current_dir_name then relative
    else Filename.concat root relative
  in
  let rec user_file directory = function
    | [] -> false
    | [ last ] -> entry_of_kind Unix.stat Unix.S_REG directory (last ^ ".voxi")
    | segment :: rest ->
        entry_of_kind Unix.lstat Unix.S_DIR directory segment
        && user_file (Filename.concat directory segment) rest
  in
  let loaded = Hashtbl.create 16 and order = ref [] in
  let package_roots = Hashtbl.create 16 in
  let rec load_module ~key ~name ~path ~std ~stack ?(root = root_directory)
      source =
    Hashtbl.replace package_roots path root;
    let file, errors = Parser.parse source in
    let module_ =
      {
        name;
        path;
        source;
        file;
        std;
        errors = ref (List.rev errors);
        local_uses = ref [];
        interface =
          {
            owner = name;
            values = Hashtbl.create 16;
            constructors = Hashtbl.create 16;
            types = Hashtbl.create 16;
            fields = Hashtbl.create 16;
          };
        imports = [];
      }
    in
    Hashtbl.add loaded key module_;
    order := module_ :: !order;
    let stack = (key, name) :: stack in
    module_.imports <-
      List.map
        (fun import -> (import, resolve_import module_ stack import))
        file.imports;
    module_
  and resolve_import importer stack { module_name; _ } =
    let name = dotted module_name.value in
    let relative = String.concat "/" module_name.value ^ ".voxi" in
    let importer_root = Hashtbl.find package_roots importer.path in
    let root =
      if importer.std then importer_root
      else
        Option.value ~default:importer_root
          (List.assoc_opt (List.hd module_name.value) (packages importer_root))
    in
    let user_path = under root relative in
    let buffered = if importer.std then None else buffer user_path in
    let user_file =
      (not importer.std)
      && (buffered <> None
         || user_file root module_name.value
            && (root = root_directory || inside root user_path))
    in
    let target =
      match List.assoc_opt name std with
      | Some source ->
          if user_file then
            error importer module_name.span (name ^ " is a standard module");
          Ok
            ("std:" ^ name, Filename.concat std_directory relative, true, source)
      | None when user_file -> (
          let key = "file:" ^ canonical user_path in
          match buffered with
          | Some source -> Ok (key, user_path, false, source)
          | None -> (
              try
                Ok
                  ( key,
                    user_path,
                    false,
                    In_channel.with_open_bin user_path In_channel.input_all )
              with Sys_error message -> Error message))
      | None -> Error ("unknown module " ^ name)
    in
    match target with
    | Error message ->
        error importer module_name.span message;
        None
    | Ok (key, path, std, source) -> (
        if List.mem_assoc key stack then begin
          let rec cycle = function
            | (stacked, stacked_name) :: rest ->
                if stacked = key then [ stacked_name ]
                else stacked_name :: cycle rest
            | [] -> []
          in
          let names = List.rev (cycle stack) @ [ name ] in
          error importer module_name.span
            ("import cycle: " ^ String.concat " -> " names)
        end;
        match Hashtbl.find_opt loaded key with
        | Some module_ -> Some module_
        | None -> Some (load_module ~key ~name ~path ~std ~stack ~root source))
  in
  let prelude =
    load_module ~key:"std:Prelude" ~name:"Prelude"
      ~path:(Filename.concat std_directory "Prelude.voxi")
      ~std:true ~stack:[] (List.assoc "Prelude" std)
  in
  let root_name = Filename.remove_extension (Filename.basename root_path) in
  let root_file =
    let given = Filename.basename root_path in
    let same_letters name =
      String.lowercase_ascii name = String.lowercase_ascii given
    in
    if entry root_directory given then given
    else
      match
        Array.find_opt same_letters
          (try Sys.readdir root_directory with Sys_error _ -> [||])
      with
      | Some on_disk -> on_disk
      | None -> given
  in
  let root =
    load_module
      ~key:("file:" ^ canonical (under root_directory root_file))
      ~name:root_name ~path:root_path ~std:false ~stack:[] root_source
  in
  let others = List.filter (fun m -> m != root) (List.rev !order) in
  (prelude, root :: others)

let declare module_ table name (span : Span.t) value =
  if Hashtbl.mem table name then
    error module_ span ("duplicate declaration of " ^ name)
  else Hashtbl.add table name value

let distinct module_ (names : name list) =
  ignore
    (List.fold_left
       (fun seen (name : name) ->
         if List.mem name.value seen then (
           error module_ name.span ("duplicate declaration of " ^ name.value);
           seen)
         else name.value :: seen)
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
      let after = equations_named subject.value rest in
      if Hashtbl.mem values subject.value then
        error module_ subject.span ("duplicate declaration of " ^ subject.value)
      else (
        Hashtbl.add values subject.value subject.span;
        if after == rest && not module_.std then
          error module_ subject.span
            ("signature of " ^ subject.value ^ " has no equations"));
      pair_signatures module_ after
  | { value = Equation equation; _ } :: rest ->
      let name = equation.value.name in
      if Hashtbl.mem values name.value then
        error module_ name.span ("duplicate declaration of " ^ name.value)
      else (
        Hashtbl.add values name.value name.span;
        error module_ name.span
          ("equations of " ^ name.value ^ " have no signature"));
      pair_signatures module_ (equations_named name.value rest)
  | _ :: rest -> pair_signatures module_ rest
  | [] -> ()

let build_interface module_ =
  let { values; constructors; types; fields; _ } = module_.interface in
  let declare_type (name : name) kind members =
    declare module_ types name.value name.span
      { kind; members; id = module_.name ^ "." ^ name.value }
  in
  List.iter
    (fun declaration ->
      match declaration.value with
      | Type { name; definition; _ } -> (
          declare_type name Type_kind [];
          match definition with
          | Variants variants ->
              List.iter
                (fun ((variant : name), _) ->
                  declare module_ constructors variant.value variant.span
                    variant.span)
                variants
          | Fields record ->
              declare module_ constructors name.value name.span name.span;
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
              declare module_ values method_.value method_.span method_.span)
            methods
      | Instance _ | Signature _ | Equation _ | Test _ -> ())
    module_.file.declarations;
  pair_signatures module_ module_.file.declarations;
  let own_name = last (String.split_on_char '.' module_.name) in
  match Hashtbl.find_opt types own_name with
  | Some { kind = Capability_kind; members; _ } ->
      List.iter
        (fun operation ->
          Option.iter
            (fun span ->
              error module_ span ("duplicate declaration of " ^ operation))
            (Hashtbl.find_opt values operation))
        members
  | _ -> ()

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
  prelude : interface option;
  all_fields : (string, unit) Hashtbl.t;
}

(* [Unchecked] is a name reached through a module that could not be loaded:
   its error is already reported at the [use]. *)
type 'a found = Found of 'a | Missing | Ambiguous | Unchecked
type position = In_type | In_context | Instance_head | Handler_head

let report env span message = error env.module_ span message

let import_named env name =
  List.find_opt (fun entry -> entry.import_name = name) env.imports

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

let lookup_type env names =
  let type_in name interface = Hashtbl.find_opt interface.types name in
  let pun entry = in_import entry (type_in entry.module_last) in
  match names with
  | [ name ] ->
      first_found
        [
          (match type_in name env.module_.interface with
          | Some found -> Found found
          | None -> Missing);
          (match import_named env name with
          | Some entry -> pun entry
          | None -> Missing);
          (match Option.bind env.prelude (type_in name) with
          | Some found -> Found found
          | None -> Missing);
        ]
  | _ ->
      either
        (match import_named env (dotted names) with
        | Some entry -> pun entry
        | None -> Missing)
        (match import_named env (dotted (init names)) with
        | Some entry -> in_import entry (type_in (last names))
        | None -> Missing)

type member =
  | Member of string
  | Operation of { capability : string; operation : string }

let operation_of name kind_name interface =
  match Hashtbl.find_opt interface.types kind_name with
  | Some { kind = Capability_kind; members; id } when List.mem name members ->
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
let is_upper name = Lexer.is_upper name.[0]

let lookup_member env qualifiers member =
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
        match import_named env (dotted prefix) with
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

let qualified env qualifiers member span =
  let name = dotted (qualifiers @ [ member ]) in
  match lookup_member env qualifiers member with
  | Found _ | Unchecked -> ()
  | Ambiguous -> report env span ("ambiguous name " ^ name)
  | Missing ->
      report env span
        ((if is_upper member then "unknown constructor " else "unknown name ")
        ^ name)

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
  | Unchecked -> None
  | Missing ->
      report env span (unknown ^ name);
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
  if not (Hashtbl.mem env.all_fields name) then
    report env span ("unknown field " ^ name)

let rec bind env (pattern : pattern) bound =
  match pattern.value with
  | Wildcard | Int_pattern _ | Text_pattern _ | Unit_pattern -> bound
  | Variable_pattern name ->
      if List.exists (fun binding -> binding.name = name) bound then (
        report env pattern.span ("duplicate declaration of " ^ name);
        bound)
      else { name; span = pattern.span; used = false } :: bound
  | Constructor_pattern (names, arguments) ->
      constructor env names.value names.span;
      List.fold_left
        (fun bound argument -> bind env argument bound)
        bound arguments
  | Tuple_pattern patterns | List_pattern patterns ->
      List.fold_left
        (fun bound pattern -> bind env pattern bound)
        bound patterns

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

let rec qualifiers_of (expression : expression) =
  match expression.value with
  | Constructor name -> Some [ name ]
  | Access (target, member) when is_upper member.value ->
      Option.map (fun names -> names @ [ member.value ]) (qualifiers_of target)
  | _ -> None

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
  | Tuple items | List_literal items -> List.iter recurse items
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
          if not env.module_.std then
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

let resolve ~prelude ~all_fields module_ =
  let imports =
    List.fold_left
      (fun entries ({ module_name; alias }, target) ->
        let import_name, span =
          match alias with
          | Some alias -> (alias.value, alias.span)
          | None -> (dotted module_name.value, module_name.span)
        in
        if
          List.exists (fun entry -> entry.import_name = import_name) entries
          || Hashtbl.mem module_.interface.types import_name
        then (
          error module_ span ("duplicate declaration of " ^ import_name);
          entries)
        else
          {
            import_name;
            module_last = last module_name.value;
            target = Option.map (fun target -> target.interface) target;
            span;
            used = false;
          }
          :: entries)
      [] module_.imports
  in
  let prelude = if module_ == prelude then None else Some prelude.interface in
  let env = { module_; imports; prelude; all_fields } in
  List.iter (declaration env) module_.file.declarations;
  List.iter
    (fun (entry : import_entry) ->
      if (not entry.used) && entry.target <> None then
        report env entry.span ("unused import " ^ entry.import_name))
    imports;
  env

(* Loads the program and resolves its names. The first module is the file
   given to the compiler, the others follow, the standard ones included. *)
let program ?(std = Std_modules.modules) ?(packages = fun _ -> [])
    ?(buffer = fun _ -> None) root_path root_source =
  let prelude, modules = load ~std ~packages ~buffer root_path root_source in
  List.iter build_interface modules;
  let all_fields = Hashtbl.create 64 in
  List.iter
    (fun module_ ->
      Hashtbl.iter
        (fun name () -> Hashtbl.replace all_fields name ())
        module_.interface.fields)
    modules;
  List.map (resolve ~prelude ~all_fields) modules

let errors envs =
  List.map
    (fun env ->
      let module_ = env.module_ in
      ( module_.path,
        module_.source,
        List.stable_sort
          (fun ((left : Span.t), _) ((right : Span.t), _) ->
            compare left.start right.start)
          (List.rev !(module_.errors)) ))
    envs
