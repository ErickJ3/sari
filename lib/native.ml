(* `voxi build`: the checked program as one C file, the runtime included,
   compiled by the system C compiler.

     typed tree --Lower--> Ir --Perceus--> Ir with dup/drop --> C *)

open Ir

let var v = "v" ^ string_of_int v
let atom = function Var v -> var v | Static s -> s
let atoms list = String.concat ", " (List.map atom list)

let array = function
  | [] -> "NULL"
  | list -> Printf.sprintf "(V[]){%s}" (atoms list)

let path (v, indexes) =
  List.fold_left (fun e i -> Printf.sprintf "VX_F(%s, %d)" e i) (var v) indexes

let test (where, test) =
  let at = path where in
  match test with
  | Tag tag -> Printf.sprintf "vx_tag(%s) == %d" at tag
  | Int n -> Printf.sprintf "vx_int(%s) == %s" at (Lower.int64_literal n)
  | Text s ->
      Printf.sprintf "vx_text_is(%s, %s, %d)" at (Lower.c_string s)
        (String.length s)
  | Cons -> at ^ " != VX_NIL"
  | Nil -> at ^ " == VX_NIL"

let rhs out x = function
  | Atom a -> Printf.bprintf out "  %s = %s;\n" x (atom a)
  | Call (f, args) ->
      Printf.bprintf out "  %s = vx_run(vx_apply(%s, %d, %s));\n" x (atom f)
        (List.length args) (array args)
  | Known (name, Direct, args) ->
      Printf.bprintf out "  %s = vx_run(%s(%s));\n" x name (atoms args)
  | Known (name, Code, self :: args) ->
      Printf.bprintf out "  %s = vx_run(%s(%s, %s));\n" x name (atom self)
        (array args)
  | Known (_, Code, []) -> invalid_arg "Native.rhs: a closure call without self"
  | Prim { name; args; array = false; _ } ->
      Printf.bprintf out "  %s = %s(%s);\n" x name (atoms args)
  | Prim { name; args; array = true; _ } ->
      Printf.bprintf out "  %s = %s(%d, %s);\n" x name (List.length args)
        (array args)
  | Alloc { tag; args; token } ->
      Printf.bprintf out "  %s = vx_con(%s, %d, %d);\n" x
        (match token with Some t -> var t | None -> "0")
        tag (List.length args);
      List.iteri
        (fun i a -> Printf.bprintf out "  VX_F(%s, %d) = %s;\n" x i (atom a))
        args
  | Field { path = p; _ } ->
      Printf.bprintf out "  %s = %s;\n  vx_dup(%s);\n" x (path p) x
  | Captured (v, i) ->
      Printf.bprintf out "  %s = VX_FREE(%s, %d);\n  vx_dup(%s);\n" x (var v) i
        x
  | Member (v, i) ->
      Printf.bprintf out "  %s = vx_member(%s, %d);\n" x (var v) i
  | Closure { code; arity; captures } ->
      Printf.bprintf out "  %s = vx_closure_new(%s, %d, %d);\n" x code arity
        (List.length captures);
      List.iteri
        (fun i a -> Printf.bprintf out "  VX_FREE(%s, %d) = %s;\n" x i (atom a))
        captures
  | Reuse v -> Printf.bprintf out "  %s = vx_reuse_token(%s);\n" x (var v)

let rec expr out ~params ~join e =
  let continue = expr out ~params ~join in
  match e with
  | Let (x, r, body) ->
      rhs out (var x) r;
      continue body
  | If (tests, yes, no) ->
      Printf.bprintf out "  if (%s) {\n"
        (if tests = [] then "1" else String.concat " && " (List.map test tests));
      continue yes;
      Buffer.add_string out "  } else {\n";
      continue no;
      Buffer.add_string out "  }\n"
  | Join (x, e, rest) ->
      Buffer.add_string out "  {\n";
      expr out ~params ~join:(Some x) e;
      Buffer.add_string out "  }\n";
      continue rest
  | Jump a -> (
      match join with
      | Some x -> Printf.bprintf out "  %s = %s;\n" (var x) (atom a)
      | None -> invalid_arg "Native.expr: a jump outside a join")
  | Return a -> Printf.bprintf out "  return %s;\n" (atom a)
  | Tail (f, args) ->
      Printf.bprintf out "  return vx_tail(%s, %d, %s);\n" (atom f)
        (List.length args) (array args)
  | Loop args ->
      Buffer.add_string out "  {\n";
      List.iteri
        (fun i a -> Printf.bprintf out "  V t%d = %s;\n" i (atom a))
        args;
      List.iteri
        (fun i p -> Printf.bprintf out "  %s = t%d;\n" (var p) i)
        params;
      Buffer.add_string out "  goto top;\n  }\n"
  | Unreachable -> Buffer.add_string out "  return vx_unreachable();\n"
  | Dup (v, e) ->
      Printf.bprintf out "  vx_dup(%s);\n" (var v);
      continue e
  | Drop (v, e) ->
      Printf.bprintf out "  vx_drop(%s);\n" (var v);
      continue e
  | Free_token (v, e) ->
      Printf.bprintf out "  vx_free_token(%s);\n" (var v);
      continue e

let rec locals acc = function
  | Let (x, _, body) -> locals (x :: acc) body
  | If (_, yes, no) -> locals (locals acc yes) no
  | Join (x, e, rest) -> locals (locals (x :: acc) e) rest
  | Dup (_, e) | Drop (_, e) | Free_token (_, e) -> locals acc e
  | Jump _ | Return _ | Tail _ | Loop _ | Unreachable -> acc

let signature (f : fn) =
  match (f.form, f.params) with
  | Direct, [] -> Printf.sprintf "static V %s(void)" f.name
  | Direct, params ->
      Printf.sprintf "static V %s(%s)" f.name
        (String.concat ", " (List.map (fun p -> "V " ^ var p) params))
  | Code, self :: _ ->
      Printf.sprintf "static V %s(V %s, V *args)" f.name (var self)
  | Code, [] -> invalid_arg "Native.signature: a closure without self"

let fn out (f : fn) =
  Printf.bprintf out "%s {\n" (signature f);
  (match (f.form, f.params) with
  | Code, _ :: params ->
      List.iteri
        (fun i p -> Printf.bprintf out "  V %s = args[%d];\n" (var p) i)
        params;
      if params = [] then Buffer.add_string out "  (void)args;\n"
  | _ -> ());
  let declared = List.sort_uniq compare (locals [] f.body) in
  if declared <> [] then
    Printf.bprintf out "  V %s;\n" (String.concat ", " (List.map var declared));
  Buffer.add_string out "  VX_CHECK_STACK();\ntop:\n";
  expr out ~params:f.params ~join:None f.body;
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
  | Tail (_, args) | Loop args -> max acc (List.length args)
  | Dup (_, e) | Drop (_, e) | Free_token (_, e) -> max_arguments acc e
  | Jump _ | Return _ | Unreachable -> acc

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
    ("MISSING", "Files.Missing");
    ("DENIED", "Files.Denied");
    ("FAILED", "Files.Failed");
  ]

let source ~debug (lowered : Lower.output) fns =
  let out = Buffer.create 65536 in
  Buffer.add_string out "#define _POSIX_C_SOURCE 200809L\n";
  if debug then Buffer.add_string out "#define VX_DEBUG 1\n";
  let most =
    List.fold_left
      (fun acc (f : fn) ->
        max_arguments (max acc (List.length f.params)) f.body)
      (max 4 lowered.widest) fns
  in
  Printf.bprintf out "#define VX_MAX_ARGS %d\n" most;
  Printf.bprintf out "#define VX_CONSTANTS %d\n" (List.length lowered.constants);
  List.iter
    (fun (macro, name) ->
      Printf.bprintf out "#define VX_TAG_%s %d\n" macro
        (Option.value (Hashtbl.find_opt lowered.tags name) ~default:0))
    standard_tags;
  Buffer.add_string out Runtime_source.source;
  Buffer.add_char out '\n';
  List.iter
    (fun (f : fn) ->
      Printf.bprintf out "%s;\n" (signature f);
      if f.form = Direct then
        Printf.bprintf out
          "static V %s_code(V self, V *a);\n\
           static vx_closure %s_clo = {VX_STATIC(VX_CLOSURE), %s_code, %d};\n"
          f.name f.name f.name (List.length f.params))
    fns;
  List.iter
    (fun (c, _) -> Printf.bprintf out "static V caf_%s(void);\n" c)
    lowered.constants;
  Buffer.add_string out lowered.statics;
  (* state: 0 not computed, 1 being computed, 2 computed. *)
  List.iter
    (fun (c, name) ->
      Printf.bprintf out
        "static V %s_value;\n\
         static int %s_state;\n\
         static V caf_%s(void) {\n\
        \  if (%s_state == 1) vx_constant_cycle(%s);\n\
        \  if (%s_state == 0) {\n\
        \    %s_state = 1;\n\
        \    %s_value = vx_run(%s());\n\
        \    %s_state = 2;\n\
        \    vx_keep_constant(&%s_value);\n\
        \  }\n\
        \  vx_dup(%s_value);\n\
        \  return %s_value;\n\
         }\n"
        c c c c (Lower.c_string name) c c c c c c c c)
    lowered.constants;
  List.iter
    (fun (f : fn) ->
      fn out f;
      if f.form = Direct then
        Printf.bprintf out
          "static V %s_code(V self, V *a) {\n\
          \  (void)self;\n\
          \  (void)a;\n\
          \  return %s(%s);\n\
           }\n\n"
          f.name f.name
          (String.concat ", "
             (List.mapi (fun i _ -> Printf.sprintf "a[%d]" i) f.params)))
    fns;
  Buffer.add_string out
    "int main(int argc, char **argv) { return vx_main(argc, argv, vx_program); }\n";
  Buffer.contents out

let main_of (modules : Typed.module_ list) =
  let root = List.hd modules in
  let name = root.name ^ ".main" in
  List.find_map
    (function
      | Typed.Function { name = found; implicits; _ } when found = name ->
          Some (name, implicits)
      | _ -> None)
    root.declarations

let missing = Lower.missing

let c_program ~debug modules ~main =
  let lowered = Lower.program modules ~main in
  let next = ref lowered.next_var in
  let fresh () =
    incr next;
    !next
  in
  source ~debug lowered (Perceus.program ~fresh lowered.fns)

type failure = No_compiler of string | Compiler_failed

(* [CC] is a shell command, as in make: [ccache cc] and quoted paths work.
   The flags voxi adds come after its words and win, because
   -ffp-contract=off is part of the semantics of Float. *)
let compile ~c_file ~output =
  let cc =
    match Sys.getenv_opt "CC" with
    | Some cc when String.trim cc <> "" -> cc
    | _ -> "cc"
  in
  let command =
    [
      "/bin/sh";
      "-c";
      cc ^ " \"$@\"";
      "sh";
      "-O2";
      "-std=c11";
      "-ffp-contract=off";
      "-w";
      "-o";
      output;
      c_file;
      "-lm";
      "-pthread";
    ]
  in
  match
    Unix.create_process "/bin/sh" (Array.of_list command) Unix.stdin Unix.stdout
      Unix.stderr
  with
  | exception Unix.Unix_error _ -> Error (No_compiler cc)
  | pid -> (
      match snd (Unix.waitpid [] pid) with
      | WEXITED 0 -> Ok ()
      | WEXITED (126 | 127) -> Error (No_compiler cc)
      | _ -> Error Compiler_failed)

(* Why [output] cannot be written, checked before the C compiler runs so
   that the failure is the user's, not the compiler's. *)
let unwritable output =
  let check path permissions =
    match Unix.access path permissions with
    | () -> None
    | exception Unix.Unix_error (error, _, _) -> Some (Unix.error_message error)
  in
  match check (Filename.dirname output) [ Unix.W_OK; Unix.X_OK ] with
  | Some reason -> Some reason
  | None when Sys.file_exists output -> check output [ Unix.W_OK ]
  | None -> None
