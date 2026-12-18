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
  shapes : (string, shape) Hashtbl.t;
  mutable statics : static list;
  static_names : (string, string) Hashtbl.t;
  (* The class and type of each static dictionary, by its atom. *)
  instances : (string, string * string) Hashtbl.t;
  (* The C literal of each static Float and Int, by its atom. *)
  literals : (string, string) Hashtbl.t;
  (* The Sari name, implicits, type and clauses of each top-level function
     with a context, by its C name. *)
  generics :
    (string, string * string list * Types.t * Typed.clause list) Hashtbl.t;
  (* The copies of a generic function with some of its dictionaries static:
     the static dictionary of each implicit, if any, and the copy's C name. *)
  specializations : (string, string option list * string) Hashtbl.t;
  mutable fns : fn list;
  mutable constants : (string * string) list;
  mutable widest : int;
  mutable counter : int;
}

let primitives =
  [
    ("List.map", ("sr_list_map", 2, false));
    ("List.map_together", ("sr_list_map", 2, false));
    ("List.each", ("sr_list_each", 2, false));
    ("List.fold", ("sr_list_fold", 3, false));
    ("List.find", ("sr_list_find", 2, false));
    ("List.drop", ("sr_list_drop", 2, false));
    ("Text.Parse.int", ("sr_parse_int", 1, true));
    ("Text.Parse.float", ("sr_parse_float", 1, true));
    ("Float.from_int", ("sr_float_from_int", 1, true));
    ("Float.sqrt", ("sr_float_sqrt", 1, true));
    ("Float.round", ("sr_float_round", 1, true));
    ("Float.floor", ("sr_float_floor", 1, true));
    ("Float.ceil", ("sr_float_ceil", 1, true));
    ("Float.is_nan", ("sr_float_is_nan", 1, true));
    ("Float.fixed", ("sr_float_fixed", 2, true));
    ("Text.byte_length", ("sr_text_byte_length", 1, true));
    ("Text.byte_at", ("sr_text_byte_at", 2, true));
    ("Text.length", ("sr_text_length", 1, true));
    ("Text.fold", ("sr_text_fold", 3, false));
    ("Text.from_scalar", ("sr_text_from_scalar", 1, true));
    ("Text.slice", ("sr_text_slice", 3, true));
    ("Text.byte_slice", ("sr_text_byte_slice", 3, true));
    ("Text.lines", ("sr_text_lines", 1, true));
    ("Text.split_once", ("sr_text_split_once", 2, true));
    ("Text.trim", ("sr_text_trim", 1, true));
    ("Text.join", ("sr_text_join", 2, true));
    ("Bytes.length", ("sr_text_byte_length", 1, true));
    ("Bytes.get", ("sr_text_byte_at", 2, true));
    ("Bytes.slice", ("sr_bytes_slice", 3, true));
    ("Bytes.from_list", ("sr_bytes_from_list", 1, true));
    ("Bytes.to_list", ("sr_bytes_to_list", 1, true));
    ("Bytes.from_text", ("sr_bytes_from_text", 1, true));
    ("Bytes.concat", ("sr_bytes_concat", 1, true));
    ("Bytes.to_text", ("sr_bytes_to_text", 1, true));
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
  num "Prelude.Int" "sr_int_"
  @ num "Prelude.Float" "sr_float_"
  @ [
      (("Prelude.Ord", "Prelude.Int", "compare"), ("sr_int_compare", 2, true));
      ( ("Prelude.Ord", "Prelude.Float", "compare"),
        ("sr_float_compare", 2, true) );
      (("Prelude.Ord", "Prelude.Text", "compare"), ("sr_text_compare", 2, true));
      ( ("Prelude.Append", "Prelude.Text", "append"),
        ("sr_text_append", 2, false) );
      (("Prelude.Ord", "Bytes.Bytes", "compare"), ("sr_text_compare", 2, true));
      (("Prelude.Append", "Bytes.Bytes", "append"), ("sr_text_append", 2, false));
      (("Prelude.Show", "Bytes.Bytes", "show"), ("sr_show_bytes", 1, true));
      ( ("Prelude.Append", "Prelude.List", "append"),
        ("sr_list_append", 2, false) );
      (("Prelude.Show", "Prelude.Int", "show"), ("sr_show_int", 1, true));
      (("Prelude.Show", "Prelude.Float", "show"), ("sr_show_float", 1, true));
    ]

(* The real handlers, which [main] receives for the capabilities its
   context names. *)
let handlers =
  [
    ("Console.Console", [ ("print", ("sr_console_print", 1)) ]);
    ("Clock.Clock", [ ("now", ("sr_clock_now", 1)) ]);
    ( "Timer.Timer",
      [ ("elapsed", ("sr_timer_elapsed", 1)); ("sleep", ("sr_timer_sleep", 1)) ]
    );
    ("Env.Env", [ ("get", ("sr_env_get", 1)) ]);
    ("Net.Net", [ ("get", ("sr_net_get", 1)) ]);
    ("Fetch.Fetch", [ ("get_all", ("sr_fetch_get_all", 3)) ]);
    ( "Files.Files",
      [ ("read", ("sr_files_read", 1)); ("write", ("sr_files_write", 2)) ] );
    ( "Dirs.Dirs",
      [
        ("current", ("sr_dirs_current", 1));
        ("entries", ("sr_dirs_entries", 1));
        ("kind", ("sr_dirs_kind", 1));
        ("create", ("sr_dirs_create", 1));
      ] );
    ( "Blobs.Blobs",
      [
        ("read", ("sr_blobs_read", 1));
        ("write", ("sr_files_write", 2));
        ("fold", ("sr_blobs_fold", 4));
        ("replace", ("sr_blobs_replace", 2));
      ] );
    ("Process.Process", [ ("run", ("sr_process_run_command", 1)) ]);
    ("Stdin.Stdin", [ ("line", ("sr_stdin_line", 1)) ]);
    ( "Stdout.Stdout",
      [ ("write", ("sr_stdout_write", 1)); ("flush", ("sr_stdout_flush", 1)) ]
    );
    ("Stderr.Stderr", [ ("write", ("sr_stderr_write", 1)) ]);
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

let address name = "(V)&" ^ name
let closure_of c = address (c ^ "_clo")

let static p key make =
  match Hashtbl.find_opt p.static_names key with
  | Some atom -> atom
  | None ->
      let atom = make () in
      Hashtbl.add p.static_names key atom;
      atom

let define p ?(code = "") ?(names = []) c_type name value =
  p.statics <- { name; c_type; value; code; names } :: p.statics;
  address name

let int64_literal n = Printf.sprintf "(int64_t)%LuULL" n

let int_atom p n =
  let literal = int64_literal n in
  let atom =
    if
      Int64.compare n (Int64.shift_left 1L 62) < 0
      && Int64.compare n (Int64.neg (Int64.shift_left 1L 62)) >= 0
    then Printf.sprintf "SR_INT_IMM(%s)" literal
    else
      static p
        ("int:" ^ Int64.to_string n)
        (fun () ->
          define p "sr_boxed_int" (new_name p "int" "")
            (Printf.sprintf "{SR_STATIC(SR_BOXED_INT), %s}" literal))
  in
  Hashtbl.replace p.literals atom literal;
  Static atom

let float_atom p x =
  Static
    (static p
       ("float:" ^ Printf.sprintf "%h" x)
       (fun () ->
         let literal =
           if Float.is_nan x then "NAN"
           else if x = Float.infinity then "INFINITY"
           else if x = Float.neg_infinity then "-INFINITY"
           else Printf.sprintf "%h" x
         in
         let atom =
           define p "sr_float" (new_name p "float" "")
             (Printf.sprintf "{SR_STATIC(SR_FLOAT), %s}" literal)
         in
         Hashtbl.replace p.literals atom literal;
         atom))

let text_atom p s =
  Static
    (static p ("text:" ^ s) (fun () ->
         define p "sr_text" (new_name p "text" "")
           (Printf.sprintf "{SR_STATIC(SR_TEXT), %d, %s}" (String.length s)
              (c_string s))))

let static_closure p key arity code =
  static p key (fun () ->
      let name = new_name p "closure" key in
      define p
        ~code:
          (Printf.sprintf
             "static V %s_code(V self, V *a) {\n  (void)self;\n%s}\n" name code)
        "sr_closure" name
        (Printf.sprintf "{SR_STATIC(SR_CLOSURE), %s_code, %d}" name arity))

let arguments count = List.init count (Printf.sprintf "a[%d]")

let primitive_closure p c arity borrows =
  let call = Printf.sprintf "%s(%s)" c (String.concat ", " (arguments arity)) in
  let drops =
    if borrows then
      String.concat ""
        (List.map (Printf.sprintf "  sr_drop(%s);\n") (arguments arity))
    else ""
  in
  static_closure p ("primitive:" ^ c) arity
    (Printf.sprintf "  V r = %s;\n%s  return r;\n" call drops)

let constructor_closure p tag arity =
  static_closure p
    (Printf.sprintf "constructor:%d:%d" tag arity)
    arity
    (Printf.sprintf "  V c = sr_con(0, %d, %d);\n%s  return c;\n" tag arity
       (String.concat ""
          (List.mapi (Printf.sprintf "  SR_F(c, %d) = %s;\n") (arguments arity))))

let field_closure p index =
  static_closure p
    (Printf.sprintf "field:%d" index)
    1
    (Printf.sprintf
       "  V x = SR_F(a[0], %d);\n  sr_dup(x);\n  sr_drop(a[0]);\n  return x;\n"
       index)

let static_object p key fields =
  static p key (fun () ->
      define p ~names:fields
        (Printf.sprintf "struct { sr_header h; V f[%d]; }"
           (max 1 (List.length fields)))
        (new_name p "object" key)
        (Printf.sprintf "{SR_STATIC(SR_CON), {%s}}"
           (String.concat ", " (if fields = [] then [ "0" ] else fields))))

let short name =
  match String.rindex_opt name '.' with
  | Some i -> String.sub name (i + 1) (String.length name - i - 1)
  | None -> name

let enum tag = Printf.sprintf "SR_ENUM(%d)" tag
let tag_test p name = Tag (Hashtbl.find p.tags name, Hashtbl.find p.shapes name)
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
      let atom =
        static_object p (Printf.sprintf "dictionary %s %s" class_ type_) fields
      in
      Hashtbl.replace p.instances atom (class_, type_);
      atom)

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

let scalar_type type_ =
  let type_ = Types.repr type_ in
  if type_ = Types.int then Some Int64
  else if type_ = Types.float then Some Double
  else None

(* The scalar of each of the first [arity] parameters of a function of type
   [type_], and of what it returns after them. *)
let rec signature arity type_ =
  match (arity, Types.repr type_) with
  | 0, result -> ([], scalar_type result)
  | _, Types.Arrow (parameter, rest) ->
      let parameters, result = signature (arity - 1) rest in
      (scalar_type parameter :: parameters, result)
  | _ -> (List.init arity (Fun.const None), None)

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
