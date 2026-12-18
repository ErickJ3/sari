(* `sari build`: the checked program as one C file, the runtime included.

     typed tree --Lower--> Ir --Perceus--> Ir with dup/drop --> C *)

open Ir

let var v = "v" ^ string_of_int v
let atom = function Var v -> var v | Static s -> s
let atoms list = String.concat ", " (List.map atom list)

let array = function
  | [] -> "NULL"
  | list -> Printf.sprintf "(V[]){%s}" (atoms list)

let path (v, indexes) =
  List.fold_left (fun e i -> Printf.sprintf "SR_F(%s, %d)" e i) (var v) indexes

let test ~int64s (where, test) =
  let at = path where in
  match (where, test) with
  | _, Tag (tag, Immediate) -> Printf.sprintf "%s == SR_ENUM(%d)" at tag
  | _, Tag (_, Sole_cell) -> Printf.sprintf "sr_is_ptr(%s)" at
  | _, Tag (tag, Cell) -> Printf.sprintf "sr_tag(%s) == %d" at tag
  | (v, []), Int n when List.mem v int64s ->
      Printf.sprintf "%s == %s" at (Lower_state.int64_literal n)
  | _, Int n ->
      Printf.sprintf "sr_int(%s) == %s" at (Lower_state.int64_literal n)
  | _, Text s ->
      Printf.sprintf "sr_text_is(%s, %s, %d)" at (Lower_state.c_string s)
        (String.length s)
  | _, Cons -> at ^ " != SR_NIL"
  | _, Nil -> at ^ " == SR_NIL"

let known name form args =
  match (form, args) with
  | Direct, args -> Printf.sprintf "%s(%s)" name (atoms args)
  | Code, self :: args ->
      Printf.sprintf "%s(%s, %s)" name (atom self) (array args)
  | Code, [] -> invalid_arg "Emit.known: a closure call without self"

let c_type = function
  | None -> "V"
  | Some Double -> "double"
  | Some Int64 -> "int64_t"

let run ~settled name call =
  if settled name then call else "sr_run(" ^ call ^ ")"

let give_away out c { count; fields } ~unique ~shared =
  Printf.bprintf out "  if (sr_unique(%s)) {\n" c;
  for i = 0 to count - 1 do
    if not (List.mem i fields) then
      Printf.bprintf out "  sr_drop(SR_F(%s, %d));\n" c i
  done;
  Buffer.add_string out unique;
  Buffer.add_string out "  } else {\n";
  List.iter (Printf.bprintf out "  sr_dup(SR_F(%s, %d));\n" c) fields;
  Printf.bprintf out "  sr_decref(%s);\n%s  }\n" c shared

let rhs ~settled ~returns out x = function
  | Atom a -> Printf.bprintf out "  %s = %s;\n" x (atom a)
  | Call (f, args) ->
      Printf.bprintf out "  %s = sr_run(sr_apply(%s, %d, %s));\n" x (atom f)
        (List.length args) (array args)
  | Known (name, form, args) -> (
      Printf.bprintf out "  %s = %s;\n" x
        (run ~settled name (known name form args));
      match returns name with
      | Some Int64 -> Printf.bprintf out "  SR_OPAQUE_INT64(%s);\n" x
      | Some Double -> Printf.bprintf out "  SR_OPAQUE_DOUBLE(%s);\n" x
      | None -> ())
  | Prim { name; args; array = false; _ } | Unboxed { name; args; _ } ->
      Printf.bprintf out "  %s = %s(%s);\n" x name (atoms args)
  | Prim { name; args; array = true; _ } ->
      Printf.bprintf out "  %s = %s(%d, %s);\n" x name (List.length args)
        (array args)
  | Alloc { tag; args; token } -> (
      let fill ~kept =
        List.iteri
          (fun i a ->
            if not (List.mem i kept) then
              Printf.bprintf out "  SR_F(%s, %d) = %s;\n" x i (atom a))
          args
      in
      let con token =
        Printf.bprintf out "  %s = sr_con(%s, %d, %d);\n" x token tag
          (List.length args)
      in
      match token with
      | None ->
          con "0";
          fill ~kept:[]
      | Some { var = t; kept = None } ->
          con (var t);
          fill ~kept:[]
      | Some { var = t; kept = Some kept } ->
          Printf.bprintf out "  if (%s) {\n  %s = sr_reuse_in_place(%s);\n"
            (var t) x (var t);
          fill ~kept;
          Buffer.add_string out "  } else {\n";
          con "0";
          fill ~kept:[];
          Buffer.add_string out "  }\n")
  | Field { path = p; borrowed = true; _ } ->
      Printf.bprintf out "  %s = %s;\n" x (path p)
  | Field { path = p; borrowed = false; _ } ->
      Printf.bprintf out "  %s = %s;\n  sr_dup(%s);\n" x (path p) x
  | Captured (v, i) ->
      Printf.bprintf out "  %s = SR_FREE(%s, %d);\n  sr_dup(%s);\n" x (var v) i
        x
  | Member (v, i) ->
      Printf.bprintf out "  %s = sr_member(%s, %d);\n" x (var v) i
  | Closure { code; arity; captures } ->
      Printf.bprintf out "  %s = sr_closure_new(%s, %d, %d);\n" x code arity
        (List.length captures);
      List.iteri
        (fun i a -> Printf.bprintf out "  SR_FREE(%s, %d) = %s;\n" x i (atom a))
        captures
  | Reuse (v, { fields = []; _ }) ->
      Printf.bprintf out "  %s = sr_reuse_token(%s);\n" x (var v)
  | Reuse (v, taken) ->
      let c = var v in
      give_away out c taken
        ~unique:(Printf.sprintf "  %s = %s;\n" x c)
        ~shared:(Printf.sprintf "  %s = 0;\n" x)

let lent_args borrows args = List.filteri (fun i _ -> List.nth borrows i) args

(* Returns what [call] returns, a [result], [call] having taken its
   arguments owned: [lent] are the ones its function only borrows, dropped
   once it returns. *)
let return_owned out ~result call lent =
  if lent = [] then Printf.bprintf out "  return %s;\n" call
  else (
    Printf.bprintf out "  {\n  %s r = %s;\n" (c_type result) call;
    List.iter (Printf.bprintf out "  sr_drop(%s);\n") lent;
    Buffer.add_string out "  return r;\n  }\n")

let tail out f args =
  Printf.bprintf out "  return sr_tail(%s, %d, %s);\n" (atom f)
    (List.length args) (array args)

let rec expr out ~settled ~lent ~returns ~int64s ~params ~join e =
  let continue = expr out ~settled ~lent ~returns ~int64s ~params ~join in
  match e with
  | Let (x, r, body) ->
      rhs ~settled ~returns out (var x) r;
      continue body
  | If (tests, yes, no) ->
      Printf.bprintf out "  if (%s) {\n"
        (if tests = [] then "1"
         else String.concat " && " (List.map (test ~int64s) tests));
      continue yes;
      Buffer.add_string out "  } else {\n";
      continue no;
      Buffer.add_string out "  }\n"
  | Join (x, e, rest) ->
      Buffer.add_string out "  {\n";
      expr out ~settled ~lent ~returns ~int64s ~params ~join:(Some x) e;
      Buffer.add_string out "  }\n";
      continue rest
  | Jump a -> (
      match join with
      | Some x -> Printf.bprintf out "  %s = %s;\n" (var x) (atom a)
      | None -> invalid_arg "Emit.expr: a jump outside a join")
  | Return a -> Printf.bprintf out "  return %s;\n" (atom a)
  | Tail (Known (name, form, args)) when settled name ->
      return_owned out ~result:(returns name) (known name form args)
        (match Hashtbl.find_opt lent name with
        | Some borrows -> List.map var (atom_vars (lent_args borrows args))
        | None -> [])
  | Tail (Known (name, Direct, args)) ->
      tail out (Static (Lower_state.closure_of name)) args
  | Tail (Known (_, Code, self :: args) | Call (self, args)) ->
      tail out self args
  | Tail _ ->
      invalid_arg "Emit.expr: a tail call of neither a closure nor a function"
  | Loop args ->
      Buffer.add_string out "  {\n";
      List.iteri
        (fun i (a, (_, kind)) ->
          Printf.bprintf out "  %s t%d = %s;\n" (c_type kind) i (atom a))
        (List.combine args params);
      List.iteri
        (fun i (p, _) -> Printf.bprintf out "  %s = t%d;\n" (var p) i)
        params;
      Buffer.add_string out "  goto top;\n  }\n"
  | Unreachable -> Buffer.add_string out "  return sr_unreachable();\n"
  | Dup (v, e) ->
      Printf.bprintf out "  sr_dup(%s);\n" (var v);
      continue e
  | Drop (v, e) ->
      Printf.bprintf out "  sr_drop(%s);\n" (var v);
      continue e
  | Drop_taken (v, taken, e) ->
      let c = var v in
      give_away out c taken
        ~unique:(Printf.sprintf "  sr_free_cell(%s);\n" c)
        ~shared:"";
      continue e
  | Free_token (v, e) ->
      Printf.bprintf out "  sr_free_token(%s);\n" (var v);
      continue e

let rec locals acc = function
  | Let (x, _, body) -> locals (x :: acc) body
  | If (_, yes, no) -> locals (locals acc yes) no
  | Join (x, e, rest) -> locals (locals (x :: acc) e) rest
  | Dup (_, e) | Drop (_, e) | Drop_taken (_, _, e) | Free_token (_, e) ->
      locals acc e
  | Jump _ | Return _ | Tail _ | Loop _ | Unreachable -> acc

let kinds (f : fn) =
  List.map (fun p -> (p, List.assoc_opt p f.unboxed)) f.params

(* [linkage] is "static " for a function only its own C unit calls. *)
let signature ~linkage (f : fn) =
  let result = c_type f.returns in
  match (f.form, f.params) with
  | Direct, [] -> Printf.sprintf "%s%s %s(void)" linkage result f.name
  | Direct, _ ->
      Printf.sprintf "%s%s %s(%s)" linkage result f.name
        (String.concat ", "
           (List.map (fun (p, kind) -> c_type kind ^ " " ^ var p) (kinds f)))
  | Code, self :: _ ->
      Printf.sprintf "%sV %s(V %s, V *args)" linkage f.name (var self)
  | Code, [] -> invalid_arg "Emit.signature: a closure without self"

let fn ~settled ~lent ~returns ~linkage out (f : fn) =
  Printf.bprintf out "%s {\n" (signature ~linkage f);
  (match (f.form, f.params) with
  | Code, _ :: params ->
      List.iteri
        (fun i p -> Printf.bprintf out "  V %s = args[%d];\n" (var p) i)
        params;
      if params = [] then Buffer.add_string out "  (void)args;\n"
  | _ -> ());
  let scalars = Ir.scalars returns f.body in
  let declared =
    List.filter
      (fun x -> not (List.mem_assoc x scalars))
      (List.sort_uniq compare (locals [] f.body))
  in
  if declared <> [] then
    Printf.bprintf out "  V %s;\n" (String.concat ", " (List.map var declared));
  let of_scalar scalar scalars =
    List.filter_map (fun (x, s) -> if s = scalar then Some x else None) scalars
  in
  let declare c_type vars =
    if vars <> [] then
      Printf.bprintf out "  %s %s;\n" c_type
        (String.concat ", " (List.map var vars))
  in
  declare "double" (of_scalar Double scalars);
  declare "int64_t" (of_scalar Int64 scalars);
  let int64s = of_scalar Int64 (f.unboxed @ scalars) in
  Buffer.add_string out "  SR_CHECK_STACK();\ntop:\n";
  expr out ~settled ~lent ~returns ~int64s ~params:(kinds f) ~join:None f.body;
  Buffer.add_string out "}\n\n"

let rec max_arguments acc = function
  | Let (_, r, body) ->
      let here =
        match r with
        | Call (_, args) | Known (_, _, args) | Prim { args; _ } ->
            List.length args
        | _ -> 0
      in
      max_arguments (max acc here) body
  | If (_, yes, no) -> max_arguments (max_arguments acc yes) no
  | Join (_, e, rest) -> max_arguments (max_arguments acc e) rest
  | Tail (Call (_, args) | Known (_, _, args)) | Loop args ->
      max acc (List.length args)
  | Tail _ -> acc
  | Dup (_, e) | Drop (_, e) | Drop_taken (_, _, e) | Free_token (_, e) ->
      max_arguments acc e
  | Jump _ | Return _ | Unreachable -> acc

(* The code of a function's static closure takes every argument owned and
   boxed: it reads and drops the ones the function takes as scalars, boxes a
   scalar result, and drops the arguments the function only borrows once it
   returns. *)
let code_wrapper out (f : fn) =
  Printf.bprintf out
    "static V %s_code(V self, V *a) {\n  (void)self;\n  (void)a;\n" f.name;
  let args =
    List.mapi
      (fun i (_, kind) ->
        match kind with
        | Some s ->
            Printf.bprintf out "  %s u%d = %s(a[%d]);\n  sr_drop(a[%d]);\n"
              (c_type kind) i (Unbox.reader s) i i;
            Printf.sprintf "u%d" i
        | None -> Printf.sprintf "a[%d]" i)
      (kinds f)
  in
  let call = Printf.sprintf "%s(%s)" f.name (String.concat ", " args) in
  let call =
    match f.returns with
    | Some s -> Printf.sprintf "%s(%s)" (Unbox.boxer s) call
    | None -> call
  in
  return_owned out ~result:None call (lent_args (Ir.borrows f) args);
  Buffer.add_string out "}\n\n"

let standard_tags =
  [
    ("TRUE", "Prelude.True");
    ("FALSE", "Prelude.False");
    ("NOTHING", "Prelude.Nothing");
    ("JUST", "Prelude.Just");
    ("OK", "Prelude.Ok");
    ("ERR", "Prelude.Err");
    ("DURATION", "Clock.Duration");
    ("REFUSED", "Net.Refused");
    ("TIMEOUT", "Net.Timeout");
    ("RESPONSE", "Net.Response");
    ("BAD_LIMIT", "Fetch.BadLimit");
    ("MISSING", "Files.Missing");
    ("DENIED", "Files.Denied");
    ("FAILED", "Files.Failed");
    ("FILE", "Dirs.File");
    ("DIRECTORY", "Dirs.Directory");
    ("LINK", "Dirs.Link");
    ("OTHER", "Dirs.Other");
    ("STOP", "Blobs.Stop");
    ("INHERIT", "Process.Inherit");
    ("FINISHED", "Process.Finished");
    ("USAGE", "Process.Usage");
    ("DISCARD", "Process.Discard");
    ("EXITED", "Process.Exited");
    ("SIGNALED", "Process.Signaled");
    ("PROCESS_MISSING", "Process.Missing");
    ("PROCESS_DENIED", "Process.Denied");
    ("PROCESS_DIRECTORY", "Process.Directory");
    ("PROCESS_FAILED", "Process.Failed");
    ("STDIN_FAILED", "Stdin.Failed");
    ("STDOUT_CLOSED", "Stdout.Closed");
    ("STDOUT_FAILED", "Stdout.Failed");
    ("STDERR_CLOSED", "Stderr.Closed");
    ("STDERR_FAILED", "Stderr.Failed");
  ]

let uses_net (_, implicits) =
  List.exists (fun c -> List.mem c implicits) [ "Net.Net"; "Fetch.Fetch" ]

let net_flags = [ "-lcurl" ]

let configuration out ~debug ~net (lowered : Lower.output) fns =
  if net then
    Printf.bprintf out "/* Uses libcurl for Net: link with %s. */\n"
      (String.concat " " net_flags);
  Buffer.add_string out
    "#define _DEFAULT_SOURCE 1\n#define _DARWIN_C_SOURCE 1\n";
  Buffer.add_string out "#define _POSIX_C_SOURCE 200809L\n";
  if net then Buffer.add_string out "#define SR_NET 1\n";
  if debug then Buffer.add_string out "#define SR_DEBUG 1\n";
  let most =
    List.fold_left
      (fun acc (f : fn) ->
        max_arguments (max acc (List.length f.params)) f.body)
      (max 4 lowered.widest) fns
  in
  Printf.bprintf out "#define SR_MAX_ARGS %d\n" most;
  Printf.bprintf out "#define SR_CONSTANTS %d\n" (List.length lowered.constants);
  List.iter
    (fun (macro, name) ->
      Printf.bprintf out "#define SR_TAG_%s %d\n" macro
        (Option.value (Hashtbl.find_opt lowered.tags name) ~default:0))
    standard_tags;
  let configured =
    "SR_MAX_ARGS" :: "SR_CONSTANTS"
    :: List.map (fun (macro, _) -> "SR_TAG_" ^ macro) standard_tags
  in
  Printf.bprintf out "#define SR_CONFIG %s\n"
    (List.fold_left
       (fun name macro -> Printf.sprintf "SR_JOIN(%s, %s)" name macro)
       "sr_config" configured)

type program = {
  settled : string -> bool;
  returns : string -> scalar option;
  lent : (string, bool list) Hashtbl.t;
  constants : (string * string) list;
}

let program (lowered : Lower.output) fns =
  let lent = Hashtbl.create 256 in
  List.iter
    (fun (f : fn) ->
      if f.borrowed <> [] then Hashtbl.replace lent f.name (Ir.borrows f))
    fns;
  {
    settled = Ir.settled fns;
    returns = Ir.returns fns;
    lent;
    constants = lowered.constants;
  }

let definition { settled; lent; returns; _ } ~linkage out (f : fn) =
  fn ~settled ~lent ~returns
    ~linkage:(linkage (Partition.Function f.name))
    out f;
  if f.form = Direct then code_wrapper out f

(* The C of [fns] and [statics] after the runtime: declarations, statics,
   constants, then definitions. [linkage] gives each symbol its linkage. *)
let body program ~linkage out fns statics =
  List.iter
    (fun (f : fn) ->
      Printf.bprintf out "%s;\n"
        (signature ~linkage:(linkage (Partition.Function f.name)) f);
      if f.form = Direct then
        Printf.bprintf out
          "static V %s_code(V self, V *a);\n\
           %ssr_closure %s_clo = {SR_STATIC(SR_CLOSURE), %s_code, %d};\n"
          f.name
          (linkage (Closure_of f.name))
          f.name f.name (List.length f.params))
    fns;
  let defined = Hashtbl.create 256 in
  List.iter (fun (f : fn) -> Hashtbl.replace defined f.name ()) fns;
  let constants =
    List.filter (fun (c, _) -> Hashtbl.mem defined c) program.constants
  in
  List.iter
    (fun (c, _) ->
      Printf.bprintf out "%sV caf_%s(void);\n" (linkage (Getter c)) c)
    constants;
  List.iter
    (fun (s : static) ->
      Printf.bprintf out "%s%s%s %s = %s;\n" s.code (linkage (Object s.name))
        s.c_type s.name s.value)
    statics;
  (* state: 0 not computed, 1 being computed, 2 computed. *)
  List.iter
    (fun (c, name) ->
      Printf.bprintf out
        "static V %s_value;\n\
         static int %s_state;\n\
         %sV caf_%s(void) {\n\
        \  if (%s_state == 1) sr_constant_cycle(%s);\n\
        \  if (%s_state == 0) {\n\
        \    %s_state = 1;\n\
        \    %s_value = %s;\n\
        \    %s_state = 2;\n\
        \    sr_keep_constant(&%s_value);\n\
        \  }\n\
        \  sr_dup(%s_value);\n\
        \  return %s_value;\n\
         }\n"
        c c (linkage (Getter c)) c c
        (Lower_state.c_string name)
        c c c
        (run ~settled:program.settled c (c ^ "()"))
        c c c c)
    constants;
  List.iter (definition program ~linkage out) fns;
  if Hashtbl.mem defined "sr_program" then
    Buffer.add_string out
      "int main(int argc, char **argv) { return sr_main(argc, argv, \
       sr_program); }\n"

let source ~debug ~net (lowered : Lower.output) fns =
  let out = Buffer.create 65536 in
  configuration out ~debug ~net lowered fns;
  Buffer.add_string out "#define SR_SINGLE_UNIT 1\n";
  Buffer.add_string out Runtime_source.header;
  Buffer.add_string out Runtime_source.owner;
  if net then (
    Buffer.add_string out Runtime_source.net;
    Buffer.add_char out '\n');
  body (program lowered fns)
    ~linkage:(fun _ -> "static ")
    out fns lowered.statics;
  Buffer.contents out

(* The program as C units that compile apart and link together: the
   shared runtime.h (the configuration, then the runtime's declarations),
   owner.c (the runtime's state, for exactly one unit) and up to [count]
   units of generated code, each declaring only what it names from the
   others. A symbol that no other unit names stays static. *)
let units ~debug ~net ~count (lowered : Lower.output) fns =
  let header = Buffer.create 65536 in
  configuration header ~debug ~net lowered fns;
  Buffer.add_string header Runtime_source.header;
  let owner = Buffer.create 65536 in
  Buffer.add_string owner "#include \"runtime.h\"\n";
  Buffer.add_string owner Runtime_source.owner;
  if net then Buffer.add_string owner Runtime_source.net;
  let program = program lowered fns in
  let size f =
    let out = Buffer.create 1024 in
    definition program ~linkage:(fun _ -> "static ") out f;
    Buffer.length out
  in
  let parts =
    Partition.split ~units:count ~size
      ~constants:(List.map fst lowered.constants)
      lowered.statics fns
  in
  let exported = Hashtbl.create 256 in
  List.iter
    (fun (part : Partition.part) ->
      List.iter (fun s -> Hashtbl.replace exported s ()) part.imports)
    parts;
  let linkage s = if Hashtbl.mem exported s then "" else "static " in
  let fn_named = Hashtbl.create 256 and static_named = Hashtbl.create 64 in
  List.iter (fun (f : fn) -> Hashtbl.replace fn_named f.name f) fns;
  List.iter
    (fun (s : static) -> Hashtbl.replace static_named s.name s)
    lowered.statics;
  let import out = function
    | Partition.Function g ->
        Printf.bprintf out "%s;\n"
          (signature ~linkage:"" (Hashtbl.find fn_named g))
    | Closure_of g -> Printf.bprintf out "extern sr_closure %s_clo;\n" g
    | Getter c -> Printf.bprintf out "V caf_%s(void);\n" c
    | Object s ->
        let s = Hashtbl.find static_named s in
        Printf.bprintf out "extern %s %s;\n" s.c_type s.name
  in
  ("runtime.h", Buffer.contents header)
  :: ("owner.c", Buffer.contents owner)
  :: List.mapi
       (fun i (part : Partition.part) ->
         let out = Buffer.create 65536 in
         Buffer.add_string out "#include \"runtime.h\"\n";
         List.iter (import out) part.imports;
         body program ~linkage out part.fns part.statics;
         (Printf.sprintf "unit%d.c" (i + 1), Buffer.contents out))
       parts

let main_of (modules : Typed.module_ list) =
  let root = List.hd modules in
  let name = root.name ^ ".main" in
  List.find_map
    (function
      | Typed.Function { name = found; implicits; _ } when found = name ->
          Some (name, implicits)
      | _ -> None)
    root.declarations

let counted (lowered : Lower.output) =
  let next = ref lowered.next_var in
  let fresh () =
    incr next;
    !next
  in
  Perceus.program ~fresh (Borrow.infer lowered.fns)

let lowered modules ~main =
  Timings.measure "lowering" (fun () ->
      let lowered = Lower.program modules ~main in
      (lowered, counted lowered))

let c_program ~debug modules ~main =
  let lowered, fns = lowered modules ~main in
  Timings.measure "emission" (fun () ->
      source ~debug ~net:(uses_net main) lowered fns)

let c_units ~debug ~count modules ~main =
  let lowered, fns = lowered modules ~main in
  Timings.measure "emission" (fun () ->
      units ~debug ~net:(uses_net main) ~count lowered fns)

let own (lowered : Lower.output) fns =
  List.filteri
    (fun i (f : Ir.fn) -> i < lowered.own || f.name = "sr_program")
    fns

let ir_program modules ~main =
  let lowered = Lower.program modules ~main in
  own lowered lowered.fns

let rc_program modules ~main =
  let lowered = Lower.program modules ~main in
  own lowered (counted lowered)
