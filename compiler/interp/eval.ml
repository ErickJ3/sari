open Value
open Primitives
open Handlers

(* A constant reached again while its own value is being computed. *)
exception Constant_cycle of string

let eq_dictionary =
  Dictionary
    (function
    | "equal" -> function2 (fun a b -> bool (equal a b))
    | _ -> assert false)

let rec bind env (pattern : Typed.pattern) value =
  match (pattern, value) with
  | Wildcard, _ -> Some env
  | Bind name, _ -> Some (Env.add name value env)
  | Constructor { tag; arguments; _ }, Data d ->
      if tag = d.tag then bind_all env arguments d.arguments else None
  | Int a, Int b -> if Int64.equal a b then Some env else None
  | Text a, Text b -> if String.equal a b then Some env else None
  | Unit, Unit -> Some env
  | Tuple patterns, Tuple values -> bind_all env patterns values
  | List (patterns, None), List values ->
      if List.compare_lengths patterns values = 0 then
        bind_all env patterns values
      else None
  | List (patterns, Some tail), List values ->
      let rec heads env patterns values =
        match (patterns, values) with
        | [], values -> bind env tail (List values)
        | pattern :: patterns, value :: values ->
            Option.bind (bind env pattern value) (fun env ->
                heads env patterns values)
        | _ :: _, [] -> None
      in
      heads env patterns values
  | _ -> None

and bind_all env patterns values =
  match (patterns, values) with
  | pattern :: patterns, value :: values ->
      Option.bind (bind env pattern value) (fun env ->
          bind_all env patterns values)
  | _ -> Some env

let with_handler env = function
  | Handler { capability; _ } as handler -> Env.add capability handler env
  | _ -> assert false

(* The typed tree is compiled once into OCaml closures from the environment,
   so each reference looks up its global or instance once. *)
type code = value Env.t -> outcome
type clause = { parameters : Typed.pattern list; body : code }

let rec enter env clauses arguments =
  match clauses with
  | [] -> failwith "no equation matches"
  | clause :: rest -> (
      match bind_all env clause.parameters arguments with
      | Some env -> ( try clause.body env with Return value -> Done value)
      | None -> enter env rest arguments)

let arity clauses = List.length (List.hd clauses).parameters

(* A function with no parameters is evaluated where it is referenced. *)
let clauses_value env clauses =
  match arity clauses with
  | 0 -> run (enter env clauses [])
  | count -> Function (count, enter env clauses)

type program = {
  globals : (string, value list -> value) Hashtbl.t;
  classes :
    (string, string list * (string * clause list) list * string) Hashtbl.t;
  instances : (string * string, (string * clause list) list) Hashtbl.t;
}

let dictionary p class_ type_ =
  let methods, defaults, implicit = Hashtbl.find p.classes class_ in
  let own = Hashtbl.find p.instances (class_, type_) in
  let rec dictionary = Dictionary (fun name -> named name (Lazy.force table) ())
  and table =
    lazy
      (List.map
         (fun name ->
           let member env clauses =
             if arity clauses = 0 then fun () -> clauses_value env clauses
             else
               let f = clauses_value env clauses in
               fun () -> f
           in
           ( name,
             match List.assoc_opt name own with
             | Some clauses -> member Env.empty clauses
             | None -> (
                 match List.assoc_opt name defaults with
                 | Some clauses ->
                     member (Env.singleton implicit dictionary) clauses
                 | None ->
                     let primitive =
                       List.assoc (class_, type_, name) instance_primitives
                     in
                     fun () -> primitive) ))
         methods)
  in
  dictionary

let evidence p (evidence : Typed.evidence ref) =
  match !evidence with
  | Instance { class_; type_ } ->
      let found = lazy (dictionary p class_ type_) in
      fun _ -> Lazy.force found
  | Implicit name -> Env.find name
  | Structural -> fun _ -> eq_dictionary
  | Unresolved -> failwith "unresolved class constraint"

let rec compile_clauses p (clauses : Typed.clause list) =
  List.map
    (fun (clause : Typed.clause) ->
      { parameters = clause.parameters; body = tail p clause.body })
    clauses

(* The code of [e] in tail position: a call comes back as [Call]. *)
and tail p (e : Typed.expression) : code =
  match e.kind with
  | Apply (callee, arguments) ->
      let callee = value p callee in
      let arguments = List.map (value p) arguments in
      fun env ->
        let callee = callee env in
        Call (callee, List.map (fun argument -> argument env) arguments)
  | Pipe (argument, callee) ->
      let argument = value p argument in
      let callee = value p callee in
      fun env ->
        let argument = argument env in
        Call (callee env, [ argument ])
  | If (condition, then_branch, else_branch) ->
      let condition = value p condition in
      let then_branch = tail p then_branch in
      let else_branch = tail p else_branch in
      fun env ->
        if truth (condition env) then then_branch env else else_branch env
  | When (subject, branches) ->
      let subject = value p subject in
      let branches =
        List.map (fun (pattern, body) -> (pattern, tail p body)) branches
      in
      fun env ->
        let subject = subject env in
        let rec pick = function
          | [] -> failwith "no branch matches"
          | (pattern, body) :: rest -> (
              match bind env pattern subject with
              | Some env -> body env
              | None -> pick rest)
        in
        pick branches
  | And (left, right) ->
      let left = value p left in
      let right = tail p right in
      fun env -> if truth (left env) then right env else Done !false_
  | Or (left, right) ->
      let left = value p left in
      let right = tail p right in
      fun env -> if truth (left env) then Done !true_ else right env
  | Block statements -> block p statements
  | _ ->
      let value = value p e in
      fun env -> Done (value env)

and block p : Typed.statement list -> code = function
  | [ Expression last ] -> tail p last
  | With handlers :: rest ->
      let handlers = List.map (value p) handlers in
      let rest = block p rest in
      fun env ->
        let handlers = List.map (fun handler -> handler env) handlers in
        rest (List.fold_left with_handler env handlers)
  | Binding (pattern, e) :: rest -> (
      let e = value p e in
      let rest = block p rest in
      fun env ->
        match bind env pattern (e env) with
        | Some env -> rest env
        | None -> failwith "binding does not match")
  | Local_function (name, clauses) :: rest ->
      let clauses = compile_clauses p clauses in
      let count = arity clauses in
      let rest = block p rest in
      fun env ->
        let rec self =
          Function
            ( count,
              fun arguments -> enter (Env.add name self env) clauses arguments
            )
        in
        rest (Env.add name self env)
  | Expression e :: rest ->
      let e = value p e in
      let rest = block p rest in
      fun env ->
        ignore (e env);
        rest env
  | [] -> failwith "empty block"

(* The code of [e] outside tail position: it runs every call to the end. *)
and value p (e : Typed.expression) : value Env.t -> value =
  match e.kind with
  | Local name -> Env.find name
  | Global { name; evidence = refs } ->
      let global = lazy (Hashtbl.find p.globals name) in
      let refs = List.map (evidence p) refs in
      fun env -> Lazy.force global (List.map (fun r -> r env) refs)
  | Method { name; evidence = r; _ } ->
      let dictionary = evidence p r in
      fun env -> member (dictionary env) name
  | Operation { capability; name } ->
      fun env -> member (Env.find capability env) name
  | Constructor { name; tag; arity = 0; fields } ->
      let constant = Data { name; tag; fields; arguments = [] } in
      fun _ -> constant
  | Constructor { name; tag; arity; fields } ->
      let constructor =
        Function
          (arity, fun arguments -> Done (Data { name; tag; fields; arguments }))
      in
      fun _ -> constructor
  | Int n -> fun _ -> Int n
  | Float x -> fun _ -> Float x
  | Text parts ->
      let parts =
        List.map
          (function
            | Typed.Literal literal -> fun _ -> literal
            | Part e ->
                let e = value p e in
                fun env -> text (e env))
          parts
      in
      fun env -> Text (String.concat "" (List.map (fun part -> part env) parts))
  | Field_function name ->
      let f = function1 (fun record -> field record name) in
      fun _ -> f
  | Field (record, name) ->
      let record = value p record in
      fun env -> field (record env) name
  | Update (record, updates) -> (
      let record = value p record in
      let updates = List.map (fun (name, e) -> (name, value p e)) updates in
      fun env ->
        let record = record env in
        let updates = List.map (fun (name, e) -> (name, e env)) updates in
        match record with
        | Data d ->
            Data
              {
                d with
                arguments =
                  List.map2
                    (fun name old ->
                      Option.value (List.assoc_opt name updates) ~default:old)
                    d.fields d.arguments;
              }
        | _ -> assert false)
  | Unit -> fun _ -> Unit
  | Tuple items ->
      let items = List.map (value p) items in
      fun env -> Tuple (List.map (fun item -> item env) items)
  | List (items, None) ->
      let items = List.map (value p) items in
      fun env -> List (List.map (fun item -> item env) items)
  | List (items, Some tail) -> (
      let items = List.map (value p) items and tail = value p tail in
      fun env ->
        let items = List.map (fun item -> item env) items in
        match tail env with
        | List tail -> List (items @ tail)
        | _ -> assert false)
  | Try operand -> (
      let operand = value p operand in
      fun env ->
        match operand env with
        | Data { name = "Prelude.Ok" | "Prelude.Just"; arguments = [ v ]; _ } ->
            v
        | failure -> raise (Return failure))
  | Not operand ->
      let operand = value p operand in
      fun env -> bool (not (truth (operand env)))
  | Equal (left, right) ->
      let left = value p left in
      let right = value p right in
      fun env ->
        let left = left env in
        bool (equal left (right env))
  | Not_equal (left, right) ->
      let left = value p left in
      let right = value p right in
      fun env ->
        let left = left env in
        bool (not (equal left (right env)))
  | Compare { operator; compare; left; right } ->
      let holds =
        match operator with
        | "<" -> fun order -> order < 0L
        | "<=" -> fun order -> order <= 0L
        | ">" -> fun order -> order > 0L
        | _ -> fun order -> order >= 0L
      in
      let compare = value p compare in
      let left = value p left in
      let right = value p right in
      fun env ->
        let left = left env in
        let right = right env in
        bool (holds (int (apply (compare env) [ left; right ])))
  | Compose { forward; left; right } ->
      let left = value p left in
      let right = value p right in
      fun env ->
        let left = left env in
        let right = right env in
        let first, second = if forward then (left, right) else (right, left) in
        Function
          ( 1,
            function
            | [ x ] -> Call (second, [ apply first [ x ] ])
            | _ -> assert false )
  | Lambda (parameters, body) ->
      let clauses = [ { parameters; body = tail p body } ] in
      fun env -> clauses_value env clauses
  | Handler { capability; operations } ->
      let operations =
        List.map
          (fun (name, clauses) -> (name, compile_clauses p clauses))
          operations
      in
      fun env ->
        Handler
          {
            capability;
            operations = (fun name -> clauses_value env (named name operations));
          }
  | Apply _ | Pipe _ | If _ | When _ | And _ | Or _ | Block _ ->
      let code = tail p e in
      fun env -> run (code env)
  | Invalid -> failwith "invalid expression"

(* Without a context a function is pure, so its value is computed once, at
   the first reference. *)
let global name implicits clauses =
  match implicits with
  | [] -> (
      let value = lazy (clauses_value Env.empty clauses) in
      fun _ ->
        try Lazy.force value
        with Lazy.Undefined ->
          let short =
            match String.rindex_opt name '.' with
            | Some i -> String.sub name (i + 1) (String.length name - i - 1)
            | None -> name
          in
          raise (Constant_cycle short))
  | _ ->
      fun evidence ->
        clauses_value
          (List.fold_left2
             (fun env implicit value -> Env.add implicit value env)
             Env.empty implicits evidence)
          clauses

let load_constructors (modules : Typed.module_ list) =
  Hashtbl.reset constructors;
  List.iter
    (fun (module_ : Typed.module_) ->
      List.iter
        (function
          | Typed.Type { constructors = declared; _ } ->
              List.iter
                (fun (c : Typed.constructor) ->
                  Hashtbl.replace constructors c.constructor c)
                declared
          | _ -> ())
        module_.declarations)
    modules;
  set_prelude ()

let load modules =
  load_constructors modules;
  let p =
    {
      globals = Hashtbl.create 64;
      classes = Hashtbl.create 16;
      instances = Hashtbl.create 16;
    }
  in
  List.iter
    (fun (module_ : Typed.module_) ->
      List.iter
        (fun (binding : Foreign_binding.t) ->
          match List.assoc_opt binding.id Foreign_table.functions with
          | Some foreign ->
              Hashtbl.replace p.globals binding.id (fun _ -> foreign)
          | None ->
              failwith
                ("no interpreter implementation for foreign binding "
               ^ binding.id))
        module_.foreign;
      List.iter
        (function
          | Typed.Function { name; clauses = []; _ } ->
              let primitive = List.assoc name primitives in
              Hashtbl.replace p.globals name (fun _ -> primitive)
          | Typed.Function { name; implicits; clauses; _ } ->
              Hashtbl.replace p.globals name
                (global name implicits (compile_clauses p clauses))
          | Class { name; methods; defaults; implicit } ->
              Hashtbl.replace p.classes name
                ( methods,
                  List.map
                    (fun (name, clauses) -> (name, compile_clauses p clauses))
                    defaults,
                  implicit )
          | Instance { class_; type_; methods } ->
              Hashtbl.replace p.instances (class_, type_)
                (List.map
                   (fun (name, clauses) -> (name, compile_clauses p clauses))
                   methods)
          | Type _ | Capability _ | Test _ -> ())
        module_.declarations)
    modules;
  p

(* The real handler that a provider's entry builds when applied to its raw
   foreign capability, whose operations are the generated wrappers. *)
let provided p (modules : Typed.module_ list) capability entry =
  let raw =
    List.find_map
      (fun (m : Typed.module_) ->
        List.find_map
          (function
            | Typed.Function { name; implicits = [ raw ]; _ } when name = entry
              ->
                Some raw
            | _ -> None)
          m.declarations)
      modules
  in
  match raw with
  | None -> failwith ("no real provider for " ^ capability)
  | Some raw ->
      let operations name =
        List.assoc (raw ^ "." ^ name) Foreign_table.functions
      in
      apply
        (Hashtbl.find p.globals entry
           [ Handler { capability = raw; operations } ])
        [ Unit ]

let main_name (modules : Typed.module_ list) =
  let root = List.hd modules in
  let name = root.name ^ ".main" in
  List.find_map
    (function
      | Typed.Function { name = found; implicits; _ } when found = name ->
          Some (name, implicits)
      | _ -> None)
    root.declarations

let has_main modules = Option.is_some (main_name modules)

let run_main modules arguments =
  let p = load modules in
  match main_name modules with
  | None -> invalid_arg "Interp.run_main: no main"
  | Some (name, implicits) ->
      let handler capability =
        match List.assoc_opt capability Host.entries with
        | Some (_, entry) -> provided p modules capability entry
        | None ->
            let operations = (List.assoc capability handlers) () in
            Handler
              { capability; operations = (fun name -> named name operations) }
      in
      let main = Hashtbl.find p.globals name (List.map handler implicits) in
      Fun.protect
        ~finally:(fun () -> try flush_output () with Unix.Unix_error _ -> ())
        (fun () ->
          match apply main [ List (List.map (fun a -> Text a) arguments) ] with
          | Int status when status >= 0L && status <= 255L ->
              Int64.to_int status
          | Int _ -> 1
          | _ -> 0)

type verdict = Passed | Failed | Unequal of string * string

let escaped text =
  String.concat ""
    (List.map
       (function
         | '"' -> "\\\""
         | '\\' -> "\\\\"
         | '\n' -> "\\n"
         | '\t' -> "\\t"
         | '{' -> "\\{"
         | c -> String.make 1 c)
       (List.of_seq (String.to_seq text)))

(* A value as source text would write it. An operand of [==] holds no function
   or handler, which have no [Eq]. *)
let rec written ?(nested = false) value =
  let wrap text = if nested then "(" ^ text ^ ")" else text in
  let signed text =
    if String.starts_with ~prefix:"-" text then wrap text else text
  in
  let each = List.map (fun item -> written item) in
  match value with
  | Int n -> signed (Int64.to_string n)
  | Float x -> signed (show_float x)
  | Text text -> "\"" ^ escaped text ^ "\""
  | Bytes bytes -> Primitives.hex bytes
  | Unit -> "()"
  | Tuple items -> "(" ^ String.concat ", " (each items) ^ ")"
  | List items -> "[" ^ String.concat ", " (each items) ^ "]"
  | Data { name; arguments = []; _ } -> Types.short name
  | Data { name; arguments; _ } ->
      wrap
        (String.concat " "
           (Types.short name :: List.map (written ~nested:true) arguments))
  | Function _ | Dictionary _ | Handler _ -> assert false

let show_class = "Prelude.Show"

(* [show] when the type has a [Show] instance, except a [Text], which is
   quoted so that spaces and an empty text stay visible. *)
let printed p (type_ : Types.t) value =
  match Types.spine (Types.zonk type_) with
  | Types.Con id, _
    when Types.Con id <> Types.text && Hashtbl.mem p.instances (show_class, id)
    -> (
      match apply (member (dictionary p show_class id) "show") [ value ] with
      | Text text -> text
      | _ -> assert false)
  | _ -> written value

(* A final [a == b], in the body or after its [with] statements, as the pair
   [(a, b)] with the type of [a]: each operand is evaluated once and both stay
   at hand. *)
let rec operands (body : Typed.expression) =
  match body.kind with
  | Equal (left, right) ->
      Some ({ body with kind = Tuple [ left; right ] }, left.type_)
  | Block statements -> (
      match List.rev statements with
      | Typed.Expression last :: before ->
          Option.map
            (fun (last, type_) ->
              ( {
                  body with
                  kind = Block (List.rev (Typed.Expression last :: before));
                },
                type_ ))
            (operands last)
      | _ -> None)
  | _ -> None

let verdict p (body : Typed.expression) =
  match operands body with
  | None ->
      let body = value p body in
      fun () -> if truth (body Env.empty) then Passed else Failed
  | Some (pair, type_) -> (
      let pair = value p pair in
      fun () ->
        match pair Env.empty with
        | Tuple [ left; right ] when equal left right -> Passed
        | Tuple [ left; right ] ->
            Unequal (printed p type_ left, printed p type_ right)
        | _ -> assert false)

(* The program is loaded when its first test runs, so the tests of several
   programs can be listed before any of them runs. *)
let tests (modules : Typed.module_ list) =
  let p = lazy (load modules) in
  fun (module_ : Typed.module_) ->
    List.filter_map
      (function
        | Typed.Test { description; span; body } ->
            Some (description, span, fun () -> verdict (Lazy.force p) body ())
        | _ -> None)
      module_.declarations

(* What the standard library leaves to the implementation and this
   interpreter does not provide: bodiless signatures, primitive methods,
   capabilities, and the constructors their real handlers build. *)
let missing (modules : Typed.module_ list) =
  load_constructors modules;
  let declarations =
    List.concat_map (fun (m : Typed.module_) -> m.declarations) modules
  in
  let classes =
    List.filter_map
      (function
        | Typed.Class { name; methods; defaults; _ } ->
            Some (name, (methods, defaults))
        | _ -> None)
      declarations
  in
  let foreign_capability name =
    List.exists
      (fun (m : Typed.module_) ->
        List.exists
          (fun (binding : Foreign_binding.t) -> binding.trust = Operation name)
          m.foreign)
      modules
  in
  let unwrapped (m : Typed.module_) =
    List.filter_map
      (fun (binding : Foreign_binding.t) ->
        if List.mem_assoc binding.id Foreign_table.functions then None
        else Some binding.id)
      m.foreign
  in
  List.concat_map
    (function
      | Typed.Function { name; clauses = []; _ } ->
          if List.mem_assoc name primitives then [] else [ name ]
      | Instance { class_; type_; methods } when class_ <> "Prelude.Eq" ->
          let all, defaults = List.assoc class_ classes in
          List.filter_map
            (fun method_ ->
              if
                List.mem_assoc method_ methods
                || List.mem_assoc method_ defaults
                || List.mem_assoc (class_, type_, method_) instance_primitives
              then None
              else Some (Printf.sprintf "%s %s %s" class_ type_ method_))
            all
      | Capability { name; _ }
        when List.mem_assoc name Host.entries || foreign_capability name ->
          []
      | Capability { name; operations } -> (
          match List.assoc_opt name handlers with
          | None -> [ name ]
          | Some build -> (
              match build () with
              | exception Failure problem -> [ problem ]
              | defined ->
                  List.filter_map
                    (fun operation ->
                      if List.mem_assoc operation defined then None
                      else Some (name ^ "." ^ operation))
                    operations))
      | _ -> [])
    declarations
  @ List.concat_map unwrapped modules
