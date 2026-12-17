(* Tree-walking interpreter over the typed tree.

   A function value takes its arguments as a list and answers with an
   [outcome]: a call in tail position comes back as [Call] instead of
   running, and [run] loops over those, so tail calls do not grow the
   stack. A [try] that fails raises [Return], which the body of the
   innermost running function catches; a tail call has left that body
   already, so the handler sits inside the loop.

     run (Call (f, args)) --> body of f --> Done v ------------> v
                       ^                \-> Call (g, args') --+
                       +--------------------------------------+ *)

type value =
  | Int of int64
  | Float of float
  | Text of string
  | Unit
  | Tuple of value list
  | List of value list
  | Data of {
      name : string;
      tag : int;
      fields : string list;
      arguments : value list;
    }
  | Function of int * (value list -> outcome)
  (* A member with no parameters is evaluated at each lookup. *)
  | Dictionary of (string -> value)
  | Handler of { capability : string; operations : string -> value }

and outcome = Done of value | Call of value * value list

exception Return of value

(* A constant reached again while its own value is being computed. *)
exception Constant_cycle of string

module Env = Map.Make (String)

(* The constructors of the loaded program by name, as the checker numbered
   them, so the values the runtime builds match what patterns test. *)
let constructors : (string, Typed.constructor) Hashtbl.t = Hashtbl.create 64

let std name arity =
  match Hashtbl.find_opt constructors name with
  | Some { tag; arity = found; fields; _ } when found = arity ->
      fun arguments -> Data { name; tag; fields; arguments }
  | _ ->
      failwith
        (Printf.sprintf
           "the standard library has no constructor %s of %d arguments" name
           arity)

let constant name = std name 0 []

let unary name =
  let make = std name 1 in
  fun value -> make [ value ]

let false_ = ref Unit
let true_ = ref Unit
let nothing = ref Unit
let just = ref Fun.id
let ok = ref Fun.id
let err = ref Fun.id

let set_prelude () =
  false_ := constant "Prelude.False";
  true_ := constant "Prelude.True";
  nothing := constant "Prelude.Nothing";
  just := unary "Prelude.Just";
  ok := unary "Prelude.Ok";
  err := unary "Prelude.Err"

let bool b = if b then !true_ else !false_

let truth value =
  match (value, !true_) with
  | Data { tag; _ }, Data { tag = true_tag; _ } -> tag = true_tag
  | _ -> assert false

let rec split count list =
  match (count, list) with
  | 0, _ | _, [] -> ([], list)
  | _, head :: rest ->
      let taken, left = split (count - 1) rest in
      (head :: taken, left)

let rec run = function
  | Done value -> value
  | Call (Function (arity, body), arguments) ->
      let given = List.length arguments in
      if given = arity then run (body arguments)
      else if given < arity then
        Function (arity - given, fun rest -> body (arguments @ rest))
      else
        let now, later = split arity arguments in
        run (Call (run (body now), later))
  | Call _ -> invalid_arg "Interp.run: not a function"

let apply f arguments = run (Call (f, arguments))

let member value name =
  match value with
  | Dictionary members | Handler { operations = members; _ } -> members name
  | _ -> assert false

let named name list =
  snd (List.find (fun (key, _) -> String.equal key name) list)

let field value name =
  match value with
  | Data { fields; arguments; _ } ->
      List.assoc name (List.combine fields arguments)
  | _ -> assert false

(* IEEE on every Float, at any depth: [Just nan == Just nan] is false. *)
let rec equal a b =
  match (a, b) with
  | Int a, Int b -> Int64.equal a b
  | Float a, Float b -> a = b
  | Text a, Text b -> String.equal a b
  | Unit, Unit -> true
  | Tuple a, Tuple b | List a, List b -> List.equal equal a b
  | Data a, Data b -> a.tag = b.tag && List.equal equal a.arguments b.arguments
  | _ -> false

(* A total order: [-0.0] equals [0.0], NaN equals NaN and is above all. *)
let compare_float a b =
  match (Float.is_nan a, Float.is_nan b) with
  | true, true -> 0
  | true, false -> 1
  | false, true -> -1
  | false, false -> if a < b then -1 else if a > b then 1 else 0

(* The shortest digits that read back, written without an exponent, since a
   Voxi float literal has none. *)
let show_float x =
  if Float.is_nan x then "nan"
  else if x = Float.infinity then "inf"
  else if x = Float.neg_infinity then "-inf"
  else
    let rec shortest precision =
      let text = Printf.sprintf "%.*e" (precision - 1) x in
      if precision = 17 || float_of_string text = x then text
      else shortest (precision + 1)
    in
    let text = shortest 1 in
    let negative = text.[0] = '-' in
    let text =
      if negative then String.sub text 1 (String.length text - 1) else text
    in
    let e = String.index text 'e' in
    let digits =
      String.concat "" (String.split_on_char '.' (String.sub text 0 e))
    in
    let point =
      1 + int_of_string (String.sub text (e + 1) (String.length text - e - 1))
    in
    let count = String.length digits in
    let whole, fraction =
      if point <= 0 then ("0", String.make (-point) '0' ^ digits)
      else if point >= count then (digits ^ String.make (point - count) '0', "0")
      else (String.sub digits 0 point, String.sub digits point (count - point))
    in
    (if negative then "-" else "") ^ whole ^ "." ^ fraction

let parse_int text =
  let digits =
    if String.starts_with ~prefix:"-" text then
      String.sub text 1 (String.length text - 1)
    else text
  in
  if digits <> "" && String.for_all (fun c -> c >= '0' && c <= '9') digits then
    Int64.of_string_opt text
  else None

let function1 f =
  Function (1, function [ a ] -> Done (f a) | _ -> assert false)

let function2 f =
  Function (2, function [ a; b ] -> Done (f a b) | _ -> assert false)

let int = function Int n -> n | _ -> assert false
let float = function Float x -> x | _ -> assert false
let text = function Text s -> s | _ -> assert false
let list = function List items -> items | _ -> assert false

let rec drop count items =
  match items with
  | _ :: rest when count > 0L -> drop (Int64.pred count) rest
  | _ -> items

let primitives =
  [
    ( "List.map",
      function2 (fun f items ->
          List (List.map (fun x -> apply f [ x ]) (list items))) );
    ( "List.map_together",
      function2 (fun f items ->
          List (List.map (fun x -> apply f [ x ]) (list items))) );
    ( "List.each",
      function2 (fun f items ->
          List.iter (fun x -> ignore (apply f [ x ])) (list items);
          Unit) );
    ( "List.fold",
      Function
        ( 3,
          function
          | [ f; initial; items ] ->
              Done
                (List.fold_left
                   (fun total x -> apply f [ total; x ])
                   initial (list items))
          | _ -> assert false ) );
    ( "List.find",
      function2 (fun f items ->
          match List.find_opt (fun x -> truth (apply f [ x ])) (list items) with
          | Some x -> !just x
          | None -> !nothing) );
    ( "List.drop",
      function2 (fun count items -> List (drop (int count) (list items))) );
    ( "Text.Parse.int",
      function1 (fun s ->
          match parse_int (text s) with
          | Some n -> !just (Int n)
          | None -> !nothing) );
  ]

let primitive_method class_ type_ name f = ((class_, type_, name), f)

let instance_primitives =
  let int_op name f =
    primitive_method "Prelude.Num" "Prelude.Int" name
      (function2 (fun a b -> Int (f (int a) (int b))))
  in
  let float_op name f =
    primitive_method "Prelude.Num" "Prelude.Float" name
      (function2 (fun a b -> Float (f (float a) (float b))))
  in
  let compare type_ f =
    primitive_method "Prelude.Ord" type_ "compare"
      (function2 (fun a b -> Int (Int64.of_int (f a b))))
  in
  [
    int_op "add" Int64.add;
    int_op "subtract" Int64.sub;
    int_op "multiply" Int64.mul;
    int_op "divide" (fun a b -> if b = 0L then 0L else Int64.div a b);
    int_op "remainder" (fun a b -> if b = 0L then a else Int64.rem a b);
    float_op "add" ( +. );
    float_op "subtract" ( -. );
    float_op "multiply" ( *. );
    float_op "divide" ( /. );
    float_op "remainder" Float.rem;
    compare "Prelude.Int" (fun a b -> Int64.compare (int a) (int b));
    compare "Prelude.Float" (fun a b -> compare_float (float a) (float b));
    compare "Prelude.Text" (fun a b ->
        Int.compare (String.compare (text a) (text b)) 0);
    primitive_method "Prelude.Append" "Prelude.Text" "append"
      (function2 (fun a b -> Text (text a ^ text b)));
    primitive_method "Prelude.Append" "Prelude.List" "append"
      (function2 (fun a b -> List (list a @ list b)));
    primitive_method "Prelude.Show" "Prelude.Int" "show"
      (function1 (fun n -> Text (Int64.to_string (int n))));
    primitive_method "Prelude.Show" "Prelude.Float" "show"
      (function1 (fun x -> Text (show_float (float x))));
  ]

(* What [Files.read] and [Files.write] return on failure. *)
type file_problems = { system : Unix.error -> value; failed : string -> value }

(* OCaml refuses to make a channel for a directory, with EINVAL, so a
   directory is caught first. *)
let read_file problems path =
  match
    let descriptor = Unix.openfile path [ Unix.O_RDONLY; Unix.O_CLOEXEC ] 0 in
    if (Unix.fstat descriptor).st_kind = Unix.S_DIR then (
      Unix.close descriptor;
      raise (Unix.Unix_error (Unix.EISDIR, "read", path)));
    let channel = Unix.in_channel_of_descr descriptor in
    Fun.protect
      ~finally:(fun () -> close_in_noerr channel)
      (fun () -> In_channel.input_all channel)
  with
  | contents when String.is_valid_utf_8 contents -> !ok (Text contents)
  | _ -> !err (problems.failed "not valid UTF-8")
  | exception Unix.Unix_error (error, _, _) -> !err (problems.system error)
  | exception Sys_error reason -> !err (problems.failed reason)

let write_file problems path contents =
  match
    let channel =
      Unix.out_channel_of_descr
        (Unix.openfile path
           [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC; Unix.O_CLOEXEC ]
           0o666)
    in
    Fun.protect
      ~finally:(fun () -> close_out_noerr channel)
      (fun () ->
        Out_channel.output_string channel contents;
        Out_channel.flush channel)
  with
  | () -> !ok Unit
  | exception Unix.Unix_error (error, _, _) -> !err (problems.system error)
  | exception Sys_error reason -> !err (problems.failed reason)

let files () =
  let missing = constant "Files.Missing" in
  let denied = constant "Files.Denied" in
  let failed =
    let make = unary "Files.Failed" in
    fun reason -> make (Text reason)
  in
  let system = function
    | Unix.ENOENT -> missing
    | Unix.EACCES | Unix.EPERM -> denied
    | Unix.EISDIR -> failed "is a directory"
    | error -> failed (Unix.error_message error)
  in
  let problems = { system; failed } in
  [
    ("read", function1 (fun path -> read_file problems (text path)));
    ( "write",
      function2 (fun path contents ->
          write_file problems (text path) (text contents)) );
  ]

let console () =
  [
    ( "print",
      function1 (fun s ->
          print_string (text s);
          print_char '\n';
          Unit) );
  ]

let clock () =
  let duration = unary "Clock.Duration" in
  [
    ( "now",
      function1 (fun _ ->
          duration (Int (Int64.of_float (Unix.gettimeofday () *. 1000.)))) );
  ]

let net () =
  let refused = unary "Net.Refused" (Text "network access is not available") in
  [ ("get", function1 (fun _ -> !err refused)) ]

(* Each builder resolves the constructors it needs when it runs, so a std
   type that changed fails before the program starts. *)
let handlers =
  [
    ("Console.Console", console);
    ("Clock.Clock", clock);
    ("Net.Net", net);
    ("Files.Files", files);
  ]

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
  | List patterns, List values ->
      if List.compare_lengths patterns values = 0 then
        bind_all env patterns values
      else None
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
  | List items ->
      let items = List.map (value p) items in
      fun env -> List (List.map (fun item -> item env) items)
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

let load (modules : Typed.module_ list) =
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
  set_prelude ();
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
        (function
          | Typed.Function { name; clauses = []; _ } ->
              let primitive = List.assoc name primitives in
              Hashtbl.replace p.globals name (fun _ -> primitive)
          | Typed.Function { name; implicits; clauses } ->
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
        let operations = (List.assoc capability handlers) () in
        Handler { capability; operations = (fun name -> named name operations) }
      in
      let main = Hashtbl.find p.globals name (List.map handler implicits) in
      ignore (apply main [ List (List.map (fun a -> Text a) arguments) ])

let tests (modules : Typed.module_ list) =
  let p = load modules in
  List.filter_map
    (function
      | Typed.Test { description; body } ->
          let body = value p body in
          Some (description, fun () -> truth (body Env.empty))
      | _ -> None)
    (List.hd modules).declarations

(* What the standard library leaves to the implementation and this
   interpreter does not provide: bodiless signatures, primitive methods,
   capabilities, and the constructors their real handlers build. *)
let missing (modules : Typed.module_ list) =
  ignore (load modules);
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
