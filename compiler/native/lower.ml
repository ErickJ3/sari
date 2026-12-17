(* The typed tree to [Ir]. Each top-level function, instance method,
   lambda, local function and handler operation becomes one [Ir.fn].
   A closure captures the outer variables its body names; an implicit
   argument (a dictionary or a handler) is a variable like any other, so a
   function value keeps the handlers of the place it was written. *)

open Ir
module SMap = Map.Make (String)

(* How a name of the program runs: a runtime function, a generated function
   taking its implicit arguments then its parameters, or a constant
   computed once. *)
type impl =
  | Primitive of { c : string; arity : int; borrows : bool }
  | User of { c : string; implicits : int; params : int }
  | Constant of string

type binding = { atom : atom; known : (string * int) option }

type ctx = {
  name : string;
  outer : (ctx * binding SMap.t) option;
  mutable captured : (string * binding * atom) list;
}

type mode = Tail | Jump

type program = {
  globals : (string, impl) Hashtbl.t;
  methods : (string * string * string, impl) Hashtbl.t;
  classes : (string, string list) Hashtbl.t;
  capabilities : (string, string list) Hashtbl.t;
  records : (string, int * string list) Hashtbl.t;
  tags : (string, int) Hashtbl.t;
  statics : Buffer.t;
  static_names : (string, string) Hashtbl.t;
  mutable fns : fn list;
  mutable constants : (string * string) list;
  mutable widest : int;
  mutable counter : int;
}

let primitives =
  [
    ("List.map", ("vx_list_map", 2, false));
    ("List.map_together", ("vx_list_map", 2, false));
    ("List.each", ("vx_list_each", 2, false));
    ("List.fold", ("vx_list_fold", 3, false));
    ("List.find", ("vx_list_find", 2, false));
    ("List.drop", ("vx_list_drop", 2, false));
    ("Text.Parse.int", ("vx_parse_int", 1, true));
  ]

let method_primitives =
  let num type_ prefix =
    List.map
      (fun (name, c) -> (("Prelude.Num", type_, name), (prefix ^ c, 2, true)))
      [
        ("add", "add");
        ("subtract", "sub");
        ("multiply", "mul");
        ("divide", "div");
        ("remainder", "rem");
      ]
  in
  num "Prelude.Int" "vx_int_"
  @ num "Prelude.Float" "vx_float_"
  @ [
      (("Prelude.Ord", "Prelude.Int", "compare"), ("vx_int_compare", 2, true));
      ( ("Prelude.Ord", "Prelude.Float", "compare"),
        ("vx_float_compare", 2, true) );
      (("Prelude.Ord", "Prelude.Text", "compare"), ("vx_text_compare", 2, true));
      ( ("Prelude.Append", "Prelude.Text", "append"),
        ("vx_text_append", 2, false) );
      ( ("Prelude.Append", "Prelude.List", "append"),
        ("vx_list_append", 2, false) );
      (("Prelude.Show", "Prelude.Int", "show"), ("vx_show_int", 1, true));
      (("Prelude.Show", "Prelude.Float", "show"), ("vx_show_float", 1, true));
    ]

(* The real handlers, which [main] receives for the capabilities its
   context names. *)
let handlers =
  [
    ("Console.Console", [ ("print", ("vx_console_print", 1)) ]);
    ("Clock.Clock", [ ("now", ("vx_clock_now", 1)) ]);
    ("Net.Net", [ ("get", ("vx_net_get", 1)) ]);
    ( "Files.Files",
      [ ("read", ("vx_files_read", 1)); ("write", ("vx_files_write", 2)) ] );
  ]

let fresh p =
  p.counter <- p.counter + 1;
  p.counter

let identifier text =
  String.map
    (fun c ->
      match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' -> c | _ -> '_')
    text

let new_name p prefix hint =
  Printf.sprintf "%s%d_%s" prefix (fresh p) (identifier hint)

let closure_of c = "(V)&" ^ c ^ "_clo"

(* A C string literal; octal escapes keep every byte as it is. *)
let c_string s =
  let buffer = Buffer.create (String.length s + 2) in
  Buffer.add_char buffer '"';
  String.iter
    (fun c ->
      match c with
      | ' ' .. '~' when c <> '"' && c <> '\\' && c <> '?' ->
          Buffer.add_char buffer c
      | _ -> Buffer.add_string buffer (Printf.sprintf "\\%03o" (Char.code c)))
    s;
  Buffer.add_char buffer '"';
  Buffer.contents buffer

let static p key make =
  match Hashtbl.find_opt p.static_names key with
  | Some atom -> atom
  | None ->
      let atom = make () in
      Hashtbl.add p.static_names key atom;
      atom

let define p format = Printf.ksprintf (Buffer.add_string p.statics) format
let int64_literal n = Printf.sprintf "(int64_t)%LuULL" n

let int_atom p n =
  if
    Int64.compare n (Int64.shift_left 1L 62) < 0
    && Int64.compare n (Int64.neg (Int64.shift_left 1L 62)) >= 0
  then Static (Printf.sprintf "VX_INT_IMM(%s)" (int64_literal n))
  else
    Static
      (static p
         ("int:" ^ Int64.to_string n)
         (fun () ->
           let name = new_name p "int" "" in
           define p "static vx_boxed_int %s = {VX_STATIC(VX_BOXED_INT), %s};\n"
             name (int64_literal n);
           "(V)&" ^ name))

let float_atom p x =
  Static
    (static p
       ("float:" ^ Printf.sprintf "%h" x)
       (fun () ->
         let name = new_name p "float" "" in
         let literal =
           if Float.is_nan x then "NAN"
           else if x = Float.infinity then "INFINITY"
           else if x = Float.neg_infinity then "-INFINITY"
           else Printf.sprintf "%h" x
         in
         define p "static vx_float %s = {VX_STATIC(VX_FLOAT), %s};\n" name
           literal;
         "(V)&" ^ name))

let text_atom p s =
  Static
    (static p ("text:" ^ s) (fun () ->
         let name = new_name p "text" "" in
         define p "static vx_text %s = {VX_STATIC(VX_TEXT), %d, %s};\n" name
           (String.length s) (c_string s);
         "(V)&" ^ name))

let static_closure p key arity code =
  static p key (fun () ->
      let name = new_name p "closure" key in
      define p
        "static V %s_code(V self, V *a) {\n\
        \  (void)self;\n\
         %s}\n\
         static vx_closure %s = {VX_STATIC(VX_CLOSURE), %s_code, %d};\n"
        name code name name arity;
      "(V)&" ^ name)

let arguments count = List.init count (Printf.sprintf "a[%d]")

let primitive_closure p c arity borrows =
  let call = Printf.sprintf "%s(%s)" c (String.concat ", " (arguments arity)) in
  let drops =
    if borrows then
      String.concat ""
        (List.map (Printf.sprintf "  vx_drop(%s);\n") (arguments arity))
    else ""
  in
  static_closure p ("primitive:" ^ c) arity
    (Printf.sprintf "  V r = %s;\n%s  return r;\n" call drops)

let constructor_closure p tag arity =
  static_closure p
    (Printf.sprintf "constructor:%d:%d" tag arity)
    arity
    (Printf.sprintf "  V c = vx_con(0, %d, %d);\n%s  return c;\n" tag arity
       (String.concat ""
          (List.mapi (Printf.sprintf "  VX_F(c, %d) = %s;\n") (arguments arity))))

let field_closure p index =
  static_closure p
    (Printf.sprintf "field:%d" index)
    1
    (Printf.sprintf
       "  V x = VX_F(a[0], %d);\n  vx_dup(x);\n  vx_drop(a[0]);\n  return x;\n"
       index)

let static_object p key fields =
  static p key (fun () ->
      let name = new_name p "object" key in
      define p
        "static struct { vx_header h; V f[%d]; } %s = {VX_STATIC(VX_CON), {%s}};\n"
        (max 1 (List.length fields))
        name
        (String.concat ", " (if fields = [] then [ "0" ] else fields));
      "(V)&" ^ name)

let short name =
  match String.rindex_opt name '.' with
  | Some i -> String.sub name (i + 1) (String.length name - i - 1)
  | None -> name

let enum tag = Printf.sprintf "VX_ENUM(%d)" tag
let true_tag p = Hashtbl.find p.tags "Prelude.True"
let false_tag p = Hashtbl.find p.tags "Prelude.False"
let unsupported what = failwith ("native backend: " ^ what)

let impl_closure p = function
  | Primitive { c; arity; borrows } -> primitive_closure p c arity borrows
  | User { c; _ } -> closure_of c
  | Constant _ -> unsupported "a constant as a method"

let method_impl p class_ type_ name =
  match Hashtbl.find_opt p.methods (class_, type_, name) with
  | Some impl -> impl
  | None -> unsupported (Printf.sprintf "no method %s %s %s" class_ type_ name)

let dictionary p class_ type_ =
  static p (Printf.sprintf "dictionary:%s:%s" class_ type_) (fun () ->
      let methods = Hashtbl.find p.classes class_ in
      let fields =
        List.map
          (fun name -> impl_closure p (method_impl p class_ type_ name))
          methods
      in
      static_object p (Printf.sprintf "dictionary %s %s" class_ type_) fields)

let real_handler p capability =
  static p ("handler:" ^ capability) (fun () ->
      let operations =
        match List.assoc_opt capability handlers with
        | Some operations -> operations
        | None -> unsupported ("no handler for " ^ capability)
      in
      let fields =
        List.map
          (fun name ->
            match List.assoc_opt name operations with
            | Some (c, arity) -> primitive_closure p c arity true
            | None -> unsupported ("no operation " ^ capability ^ "." ^ name))
          (Hashtbl.find p.capabilities capability)
      in
      static_object p ("handler " ^ capability) fields)

let index_of name list =
  let rec go i = function
    | [] -> unsupported ("unknown member " ^ name)
    | x :: rest -> if String.equal x name then i else go (i + 1) rest
  in
  go 0 list

let type_head type_ =
  match fst (Types.spine type_) with
  | Types.Con id -> id
  | _ -> unsupported "a value whose type is not known"

let record p type_ =
  match Hashtbl.find_opt p.records (type_head type_) with
  | Some record -> record
  | None -> unsupported "a field of a type that is not a record"

let field_index p type_ name =
  let _, fields = record p type_ in
  (index_of name fields, List.length fields)

let bind p rhs k =
  let x = fresh p in
  Let (x, rhs, k (Var x))

let as_var p atom k =
  match atom with
  | Var v -> k v
  | Static _ ->
      let x = fresh p in
      Let (x, Atom atom, k x)

let rec lookup p ctx env name =
  match SMap.find_opt name env with
  | Some binding -> binding
  | None -> (
      match List.find_opt (fun (n, _, _) -> n = name) ctx.captured with
      | Some (_, binding, _) -> binding
      | None -> (
          match ctx.outer with
          | None -> unsupported ("unbound name " ^ name)
          | Some (outer, outer_env) -> (
              let found = lookup p outer outer_env name in
              match found.atom with
              | Static _ -> found
              | Var _ ->
                  let binding = { atom = Var (fresh p); known = found.known } in
                  ctx.captured <- ctx.captured @ [ (name, binding, found.atom) ];
                  binding)))

(* The tests and bindings of a pattern at [path]. [count] is the number of
   fields of the cell at the root of the path. *)
let rec pattern path count (pat : Typed.pattern) (tests, binds) =
  let sub index = (fst path, snd path @ index) in
  match pat with
  | Wildcard | Unit -> (tests, binds)
  | Bind name -> (tests, binds @ [ (name, path, count) ])
  | Int n -> (tests @ [ (path, Int n) ], binds)
  | Text s -> (tests @ [ (path, Text s) ], binds)
  | Constructor { tag; arguments; _ } ->
      patterns sub arguments count (tests @ [ (path, Tag tag) ], binds)
  | Tuple items -> patterns sub items count (tests, binds)
  | List items ->
      let rec cells depth items acc =
        let tails = List.init depth (fun _ -> 1) in
        match items with
        | [] -> (fst acc @ [ (sub tails, Nil) ], snd acc)
        | item :: rest ->
            let tests, binds = acc in
            let acc =
              pattern
                (sub (tails @ [ 0 ]))
                count item
                (tests @ [ (sub tails, Cons) ], binds)
            in
            cells (depth + 1) rest acc
      in
      cells 0 items (tests, binds)

and patterns sub items count acc =
  snd
    (List.fold_left
       (fun (index, acc) item ->
         (index + 1, pattern (sub [ index ]) count item acc))
       (0, acc) items)

let root_count (pat : Typed.pattern) =
  match pat with
  | Constructor { arguments; _ } -> List.length arguments
  | Tuple items -> List.length items
  | List (_ :: _) -> 2
  | _ -> 0

let match_patterns subjects pats =
  List.fold_left2
    (fun acc subject pat -> pattern (subject, []) (root_count pat) pat acc)
    ([], []) subjects pats

let rec bind_fields p env binds k =
  match binds with
  | [] -> k env
  | (name, (v, []), _) :: rest ->
      bind_fields p (SMap.add name { atom = Var v; known = None } env) rest k
  | (name, path, count) :: rest ->
      bind p
        (Field { path; count })
        (fun atom ->
          bind_fields p (SMap.add name { atom; known = None } env) rest k)

let rec values p ctx env (es : Typed.expression list) k =
  match es with
  | [] -> k []
  | e :: rest ->
      value p ctx env e (fun a ->
          values p ctx env rest (fun atoms -> k (a :: atoms)))

and leaf mode atom = match mode with Tail -> Return atom | Jump -> Jump atom

and finish p ctx mode rhs =
  match (mode, rhs) with
  | Jump, _ -> bind p rhs (fun a -> Jump a)
  | Tail, Known (name, _, args) when name = ctx.name -> Loop args
  | Tail, Known (name, Direct, args) -> Tail (Static (closure_of name), args)
  | Tail, Known (_, Code, self :: args) -> Tail (self, args)
  | Tail, Call (f, args) -> Tail (f, args)
  | Tail, _ -> bind p rhs (fun a -> Return a)

and clauses_body p ctx env subjects (clauses : Typed.clause list) mode =
  match clauses with
  | [] -> Unreachable
  | clause :: rest ->
      let tests, binds = match_patterns subjects clause.parameters in
      let body =
        bind_fields p env binds (fun env -> into p ctx env mode clause.body)
      in
      if tests = [] then body
      else If (tests, body, clauses_body p ctx env subjects rest mode)

and into p ctx env mode (e : Typed.expression) =
  let tag_test v tag = [ ((v, []), Tag tag) ] in
  match e.kind with
  | Apply (callee, args) ->
      call p ctx env callee (`Exprs args) (finish p ctx mode)
  | Pipe (argument, callee) ->
      value p ctx env argument (fun a ->
          call p ctx env callee (`Atoms [ a ]) (finish p ctx mode))
  | If (condition, yes, no) ->
      value p ctx env condition (fun a ->
          as_var p a (fun v ->
              If
                ( tag_test v (true_tag p),
                  into p ctx env mode yes,
                  into p ctx env mode no )))
  | When (subject, branches) ->
      value p ctx env subject (fun a ->
          as_var p a (fun v ->
              clauses_body p ctx env [ v ]
                (List.map
                   (fun (pat, body) -> { Typed.parameters = [ pat ]; body })
                   branches)
                mode))
  | And (left, right) ->
      value p ctx env left (fun a ->
          as_var p a (fun v ->
              If
                ( tag_test v (true_tag p),
                  into p ctx env mode right,
                  leaf mode (Static (enum (false_tag p))) )))
  | Or (left, right) ->
      value p ctx env left (fun a ->
          as_var p a (fun v ->
              If
                ( tag_test v (true_tag p),
                  leaf mode (Static (enum (true_tag p))),
                  into p ctx env mode right )))
  | Block statements -> block p ctx env mode statements
  | _ -> value p ctx env e (leaf mode)

and block p ctx env mode (statements : Typed.statement list) =
  match statements with
  | [] -> unsupported "an empty block"
  | [ Expression last ] -> into p ctx env mode last
  | With handlers :: rest ->
      values p ctx env handlers (fun atoms ->
          let env =
            List.fold_left2
              (fun env (handler : Typed.expression) atom ->
                SMap.add (type_head handler.type_) { atom; known = None } env)
              env handlers atoms
          in
          block p ctx env mode rest)
  | Binding (pat, e) :: rest ->
      value p ctx env e (fun a ->
          as_var p a (fun v ->
              let _, binds = match_patterns [ v ] [ pat ] in
              bind_fields p env binds (fun env -> block p ctx env mode rest)))
  | Local_function (name, clauses) :: rest ->
      closure p ctx env ~self:name clauses (fun atom known ->
          block p ctx (SMap.add name { atom; known = Some known } env) mode rest)
  | Expression e :: rest ->
      value p ctx env e (fun _ -> block p ctx env mode rest)

(* A closure over [clauses]; [self] names it inside its own body. *)
and closure p ctx env ?self (clauses : Typed.clause list) k =
  let arity = List.length (List.hd clauses).parameters in
  let code = new_name p "fn" (Option.value self ~default:"lambda") in
  let self_var = fresh p in
  let inner = { name = code; outer = Some (ctx, env); captured = [] } in
  let params = List.init arity (fun _ -> fresh p) in
  let env0 =
    match self with
    | Some name ->
        SMap.singleton name { atom = Var self_var; known = Some (code, arity) }
    | None -> SMap.empty
  in
  let body = clauses_body p inner env0 params clauses Tail in
  let body =
    List.fold_right
      (fun (index, (_, binding, _)) body ->
        match binding.atom with
        | Var v -> Let (v, Captured (self_var, index), body)
        | Static _ -> body)
      (List.mapi (fun i c -> (i, c)) inner.captured)
      body
  in
  p.fns <-
    { name = code; form = Code; params = self_var :: params; body } :: p.fns;
  match List.map (fun (_, _, outer) -> outer) inner.captured with
  | [] ->
      define p "static vx_closure %s_clo = {VX_STATIC(VX_CLOSURE), %s, %d};\n"
        code code arity;
      k (Static ("(V)&" ^ code ^ "_clo")) (code, arity)
  | captures ->
      bind p
        (Closure { code; arity; captures })
        (fun atom -> k atom (code, arity))

and evidence p ctx env refs =
  List.map
    (fun (r : Typed.evidence ref) ->
      match !r with
      | Instance { class_; type_ } -> Static (dictionary p class_ type_)
      | Implicit name -> (lookup p ctx env name).atom
      | Structural -> Static "(V)&vx_eq_dictionary"
      | Unresolved -> unsupported "an unresolved class constraint")
    refs

and impl_value p impl implicits k =
  match impl with
  | Primitive { c; arity; borrows } ->
      k (Static (primitive_closure p c arity borrows))
  | Constant getter ->
      bind p
        (Prim { name = getter; args = []; borrows = true; array = false })
        k
  | User { c; params = 0; _ } -> bind p (Known (c, Direct, implicits)) k
  | User { c; _ } when implicits = [] -> k (Static (closure_of c))
  | User { c; _ } -> bind p (Call (Static (closure_of c), implicits)) k

and global p name =
  match Hashtbl.find_opt p.globals name with
  | Some impl -> impl
  | None -> unsupported ("unknown function " ^ name)

and value p ctx env (e : Typed.expression) k =
  match e.kind with
  | Local name -> k (lookup p ctx env name).atom
  | Global { name; evidence = refs } ->
      impl_value p (global p name) (evidence p ctx env refs) k
  | Method { class_; name; evidence = r } -> (
      match !r with
      | Instance { class_; type_ } ->
          impl_value p (method_impl p class_ type_ name) [] k
      | Implicit implicit ->
          as_var p (lookup p ctx env implicit).atom (fun v ->
              bind p
                (Member (v, index_of name (Hashtbl.find p.classes class_)))
                k)
      | Structural -> k (Static "(V)&vx_equal_closure")
      | Unresolved -> unsupported "an unresolved class constraint")
  | Operation { capability; name } ->
      as_var p (lookup p ctx env capability).atom (fun v ->
          bind p
            (Member (v, index_of name (Hashtbl.find p.capabilities capability)))
            k)
  | Constructor { tag; arity = 0; _ } -> k (Static (enum tag))
  | Constructor { tag; arity; _ } ->
      k (Static (constructor_closure p tag arity))
  | Int n -> k (int_atom p n)
  | Float x -> k (float_atom p x)
  | Text parts ->
      let rec go acc = function
        | [] -> (
            match List.rev acc with
            | [] -> k (text_atom p "")
            | [ single ] -> k single
            | atoms ->
                bind p
                  (Prim
                     {
                       name = "vx_concat";
                       args = atoms;
                       borrows = true;
                       array = true;
                     })
                  k)
        | Typed.Literal s :: rest -> go (text_atom p s :: acc) rest
        | Part part :: rest ->
            value p ctx env part (fun a -> go (a :: acc) rest)
      in
      go [] parts
  | Field_function name ->
      let argument =
        match Types.repr e.type_ with
        | Arrow (argument, _) -> argument
        | _ -> unsupported "a field function that is not a function"
      in
      k (Static (field_closure p (fst (field_index p argument name))))
  | Field (r, name) ->
      value p ctx env r (fun a ->
          as_var p a (fun v ->
              let index, count = field_index p r.type_ name in
              bind p (Field { path = (v, [ index ]); count }) k))
  | Update (r, updates) ->
      value p ctx env r (fun a ->
          as_var p a (fun v ->
              values p ctx env (List.map snd updates) (fun atoms ->
                  let tag, fields = record p r.type_ in
                  let count = List.length fields in
                  let updated = List.combine (List.map fst updates) atoms in
                  let rec build index acc = function
                    | [] ->
                        bind p
                          (Alloc { tag; args = List.rev acc; token = None })
                          k
                    | field :: rest -> (
                        match List.assoc_opt field updated with
                        | Some atom -> build (index + 1) (atom :: acc) rest
                        | None ->
                            bind p
                              (Field { path = (v, [ index ]); count })
                              (fun atom -> build (index + 1) (atom :: acc) rest)
                        )
                  in
                  build 0 [] fields)))
  | Unit -> k (Static "VX_UNIT")
  | Tuple items ->
      values p ctx env items (fun atoms ->
          bind p (Alloc { tag = 0; args = atoms; token = None }) k)
  | List items ->
      values p ctx env items (fun atoms ->
          let rec build tail = function
            | [] -> k tail
            | item :: rest ->
                bind p
                  (Alloc { tag = 0; args = [ item; tail ]; token = None })
                  (fun cell -> build cell rest)
          in
          build (Static "VX_NIL") (List.rev atoms))
  | Try operand ->
      value p ctx env operand (fun a ->
          as_var p a (fun v ->
              let success =
                match type_head operand.type_ with
                | "Prelude.Result" -> "Prelude.Ok"
                | _ -> "Prelude.Just"
              in
              If
                ( [ ((v, []), Tag (Hashtbl.find p.tags success)) ],
                  bind p (Field { path = (v, [ 0 ]); count = 1 }) k,
                  Return (Var v) )))
  | Not operand ->
      value p ctx env operand (fun a ->
          bind p
            (Prim
               { name = "vx_not"; args = [ a ]; borrows = true; array = false })
            k)
  | Equal (left, right) | Not_equal (left, right) ->
      let kind =
        match fst (Types.spine left.type_) with
        | Types.Con "Prelude.Int" -> "vx_int_"
        | _ -> "vx_"
      in
      let name =
        kind ^ match e.kind with Equal _ -> "equal" | _ -> "not_equal"
      in
      values p ctx env [ left; right ] (fun args ->
          bind p (Prim { name; args; borrows = true; array = false }) k)
  | Compare { operator; compare; left; right } ->
      let suffix =
        match operator with
        | "<" -> "lt"
        | "<=" -> "le"
        | ">" -> "gt"
        | _ -> "ge"
      in
      let direct =
        match compare.kind with
        | Method { evidence = { contents = Instance { type_; _ } }; _ } -> (
            match type_ with
            | "Prelude.Int" -> Some "int"
            | "Prelude.Float" -> Some "float"
            | "Prelude.Text" -> Some "text"
            | _ -> None)
        | _ -> None
      in
      values p ctx env [ left; right ] (fun args ->
          match direct with
          | Some type_ ->
              bind p
                (Prim
                   {
                     name = Printf.sprintf "vx_%s_%s" type_ suffix;
                     args;
                     borrows = true;
                     array = false;
                   })
                k
          | None ->
              call p ctx env compare (`Atoms args) (fun rhs ->
                  bind p rhs (fun order ->
                      bind p
                        (Prim
                           {
                             name = "vx_sign_" ^ suffix;
                             args = [ order ];
                             borrows = true;
                             array = false;
                           })
                        k)))
  | Compose { forward; left; right } ->
      values p ctx env [ left; right ] (fun atoms ->
          let args = if forward then atoms else List.rev atoms in
          bind p
            (Prim { name = "vx_compose"; args; borrows = false; array = false })
            k)
  | Lambda (parameters, body) ->
      closure p ctx env [ { parameters; body } ] (fun atom _ -> k atom)
  | Handler { capability; operations } ->
      let rec go acc = function
        | [] -> bind p (Alloc { tag = 0; args = List.rev acc; token = None }) k
        | name :: rest ->
            closure p ctx env (List.assoc name operations) (fun atom _ ->
                go (atom :: acc) rest)
      in
      go [] (Hashtbl.find p.capabilities capability)
  | Apply (callee, args) ->
      call p ctx env callee (`Exprs args) (fun rhs -> bind p rhs k)
  | Pipe (argument, callee) ->
      value p ctx env argument (fun a ->
          call p ctx env callee (`Atoms [ a ]) (fun rhs -> bind p rhs k))
  | If _ | When _ | And _ | Or _ | Block _ ->
      let x = fresh p in
      Join (x, into p ctx env Jump e, k (Var x))
  | Invalid -> unsupported "an invalid expression"

(* A call of [callee]; [k] receives the call itself, so that a call in tail
   position can become a tail call. Arguments written as expressions are
   evaluated after the callee, the operand of [|>] before it. *)
and call p ctx env (callee : Typed.expression) args k =
  let with_args k' =
    match args with
    | `Exprs es -> values p ctx env es k'
    | `Atoms atoms -> k' atoms
  in
  let generic () =
    match args with
    | `Exprs es ->
        value p ctx env callee (fun f ->
            values p ctx env es (fun atoms -> k (Call (f, atoms))))
    | `Atoms atoms -> value p ctx env callee (fun f -> k (Call (f, atoms)))
  in
  let impl_call impl implicits =
    match impl with
    | Primitive { c; arity; borrows } ->
        with_args (fun atoms ->
            if List.length atoms = arity then
              k (Prim { name = c; args = atoms; borrows; array = false })
            else k (Call (Static (primitive_closure p c arity borrows), atoms)))
    | User { c; params; _ } when params > 0 ->
        with_args (fun atoms ->
            let given = List.length atoms in
            if given = params then k (Known (c, Direct, implicits @ atoms))
            else if given > params then
              let now = List.filteri (fun i _ -> i < params) atoms in
              let later = List.filteri (fun i _ -> i >= params) atoms in
              bind p
                (Known (c, Direct, implicits @ now))
                (fun f -> k (Call (f, later)))
            else k (Call (Static (closure_of c), implicits @ atoms)))
    | _ -> generic ()
  in
  match callee.kind with
  | Global { name; evidence = refs } -> (
      match global p name with
      | Constant _ -> generic ()
      | impl -> impl_call impl (evidence p ctx env refs))
  | Method { name; evidence = { contents = Instance { class_; type_ } }; _ } ->
      impl_call (method_impl p class_ type_ name) []
  | Method { evidence = { contents = Structural }; _ } ->
      impl_call (Primitive { c = "vx_equal"; arity = 2; borrows = true }) []
  | Constructor { tag; arity; _ } when arity > 0 ->
      with_args (fun atoms ->
          if List.length atoms = arity then
            k (Alloc { tag; args = atoms; token = None })
          else k (Call (Static (constructor_closure p tag arity), atoms)))
  | Local name -> (
      let binding = lookup p ctx env name in
      match binding.known with
      | Some (code, arity) ->
          with_args (fun atoms ->
              if List.length atoms = arity then
                k (Known (code, Code, binding.atom :: atoms))
              else k (Call (binding.atom, atoms)))
      | None -> with_args (fun atoms -> k (Call (binding.atom, atoms))))
  | _ -> generic ()

let function_body p ~name ~implicits ~env (clauses : Typed.clause list) =
  let ctx = { name; outer = None; captured = [] } in
  let implicit_vars = List.map (fun _ -> fresh p) implicits in
  let env =
    List.fold_left2
      (fun env implicit v ->
        SMap.add implicit { atom = Var v; known = None } env)
      env implicits implicit_vars
  in
  let params =
    List.init (List.length (List.hd clauses).parameters) (fun _ -> fresh p)
  in
  let body = clauses_body p ctx env params clauses Tail in
  p.fns <-
    { name; form = Direct; params = implicit_vars @ params; body } :: p.fns

let arity (clauses : Typed.clause list) =
  List.length (List.hd clauses).parameters

(* What the standard library leaves to the implementation and this backend
   does not provide. *)
let missing (modules : Typed.module_ list) =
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
      | Instance { class_; type_; methods } ->
          let all, defaults = List.assoc class_ classes in
          List.filter_map
            (fun m ->
              if
                List.mem_assoc m methods || List.mem_assoc m defaults
                || List.mem_assoc (class_, type_, m) method_primitives
              then None
              else Some (Printf.sprintf "%s %s %s" class_ type_ m))
            all
      | Capability { name; operations } -> (
          match List.assoc_opt name handlers with
          | None -> []
          | Some defined ->
              List.filter_map
                (fun op ->
                  if List.mem_assoc op defined then None
                  else Some (name ^ "." ^ op))
                operations)
      | _ -> [])
    declarations

(* [constants] pairs the C name of each constant with its Voxi name;
   [widest] is the most fields a constructor takes. *)
type output = {
  fns : fn list;
  statics : string;
  constants : (string * string) list;
  widest : int;
  tags : (string, int) Hashtbl.t;
  next_var : var;
}

(* The program whose entry point, [vx_program], calls [main] with the real
   handlers its context names and the list of arguments. *)
let program (modules : Typed.module_ list) ~main:(main_name, main_implicits) =
  let p =
    {
      globals = Hashtbl.create 64;
      methods = Hashtbl.create 64;
      classes = Hashtbl.create 16;
      capabilities = Hashtbl.create 16;
      records = Hashtbl.create 16;
      tags = Hashtbl.create 64;
      statics = Buffer.create 4096;
      static_names = Hashtbl.create 64;
      fns = [];
      constants = [];
      widest = 0;
      counter = 0;
    }
  in
  let declarations =
    List.concat_map (fun (m : Typed.module_) -> m.declarations) modules
  in
  let class_defaults = Hashtbl.create 16 in
  List.iter
    (function
      | Typed.Type { name; constructors } -> (
          List.iter
            (fun (c : Typed.constructor) ->
              Hashtbl.replace p.tags c.constructor c.tag;
              p.widest <- max p.widest c.arity)
            constructors;
          match constructors with
          | [ { fields = _ :: _ as fields; tag; _ } ] ->
              Hashtbl.replace p.records name (tag, fields)
          | _ -> ())
      | Class { name; methods; defaults; implicit } ->
          Hashtbl.replace p.classes name methods;
          Hashtbl.replace class_defaults name (defaults, implicit)
      | Capability { name; operations } ->
          Hashtbl.replace p.capabilities name operations
      | _ -> ())
    declarations;
  let bodies = ref [] in
  List.iter
    (function
      | Typed.Function { name; clauses = []; _ } -> (
          match List.assoc_opt name primitives with
          | Some (c, arity, borrows) ->
              Hashtbl.replace p.globals name (Primitive { c; arity; borrows })
          | None -> unsupported ("no primitive " ^ name))
      | Function { name; implicits; clauses } ->
          let c = new_name p "g" name in
          let params = arity clauses in
          if params = 0 && implicits = [] then (
            Hashtbl.replace p.globals name (Constant ("caf_" ^ c));
            p.constants <- (c, short name) :: p.constants)
          else
            Hashtbl.replace p.globals name
              (User { c; implicits = List.length implicits; params });
          bodies := (c, implicits, Fun.const SMap.empty, clauses) :: !bodies
      | Instance { class_; type_; methods } ->
          let defaults, implicit = Hashtbl.find class_defaults class_ in
          List.iter
            (fun m ->
              let user clauses env =
                let c = new_name p "m" (class_ ^ "_" ^ type_ ^ "_" ^ m) in
                Hashtbl.replace p.methods (class_, type_, m)
                  (User { c; implicits = 0; params = arity clauses });
                bodies := (c, [], env, clauses) :: !bodies
              in
              match (List.assoc_opt m methods, List.assoc_opt m defaults) with
              | Some clauses, _ -> user clauses (Fun.const SMap.empty)
              | None, Some clauses ->
                  user clauses (fun () ->
                      SMap.singleton implicit
                        {
                          atom = Static (dictionary p class_ type_);
                          known = None;
                        })
              | None, None -> (
                  match List.assoc_opt (class_, type_, m) method_primitives with
                  | Some (c, arity, borrows) ->
                      Hashtbl.replace p.methods (class_, type_, m)
                        (Primitive { c; arity; borrows })
                  | None ->
                      unsupported
                        (Printf.sprintf "no method %s %s %s" class_ type_ m)))
            (Hashtbl.find p.classes class_)
      | _ -> ())
    declarations;
  List.iter
    (fun (name, implicits, env, clauses) ->
      function_body p ~name ~implicits ~env:(env ()) clauses)
    (List.rev !bodies);
  let arguments = fresh p in
  let handlers = List.map (fun c -> Static (real_handler p c)) main_implicits in
  let body =
    match global p main_name with
    | Constant getter ->
        bind p
          (Prim { name = getter; args = []; borrows = true; array = false })
          (fun main -> Tail (main, [ Var arguments ]))
    | User { c; _ } -> Tail (Static (closure_of c), handlers @ [ Var arguments ])
    | Primitive _ -> unsupported "a primitive main"
  in
  p.fns <-
    { name = "vx_program"; form = Direct; params = [ arguments ]; body }
    :: p.fns;
  {
    fns = List.rev p.fns;
    statics = Buffer.contents p.statics;
    constants = List.rev p.constants;
    widest = p.widest;
    tags = p.tags;
    next_var = p.counter;
  }
