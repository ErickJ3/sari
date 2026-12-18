open Foreign_binding

type binding = { group : string; arity : int; binding : t }

let schema ~grants modules =
  let symbols = Hashtbl.create 16 in
  let normalize binding =
    let group =
      match binding.trust with
      | Trusted_pure -> "Math"
      | Operation capability -> (
          match List.assoc_opt (capability, binding.symbol) grants with
          | Some group -> group
          | None ->
              failwith (binding.symbol ^ " is not approved for " ^ capability))
    in
    let prototype = (binding.arguments, binding.result) in
    (match Hashtbl.find_opt symbols binding.symbol with
    | Some other when other <> prototype ->
        failwith ("incompatible bindings for " ^ binding.symbol)
    | _ -> Hashtbl.replace symbols binding.symbol prototype);
    { group; arity = List.length binding.arguments; binding }
  in
  List.concat_map (fun (m : Typed.module_) -> m.foreign) modules
  |> List.sort (fun a b -> String.compare a.id b.id)
  |> List.map normalize

let write channel { group; arity; binding } =
  let trust =
    match binding.trust with
    | Trusted_pure -> "trusted_pure"
    | Operation _ -> "capability"
  in
  Printf.fprintf channel "%s %s %s/%d : %s = %S\n" group trust binding.id arity
    (show_shapes (binding.arguments, binding.result))
    binding.symbol

let c_type = function
  | Int -> "int64_t"
  | Float -> "double"
  | Bool -> "_Bool"
  | Unit -> "void"
  | Text -> "sr_owned_text"
  | Maybe Int -> "sr_maybe_int"
  | (Bytes | Maybe _) as shape ->
      failwith (show_shape shape ^ " cannot cross the C boundary yet")

let c_argument = function
  | (Text | Maybe _) as shape ->
      failwith (show_shape shape ^ " cannot be a foreign argument yet")
  | shape -> c_type shape

(* The C types of results that are not scalars, shared by the host
   adapters and both backends' wrappers. An owned text is the receiver's,
   which frees it with free(); an adapter that cannot allocate returns NULL
   data with a nonzero length. *)
let abi =
  {|#include <stddef.h>
#include <stdint.h>
typedef struct { char *data; size_t len; } sr_owned_text;
enum { SR_FOREIGN_NOTHING = 0, SR_FOREIGN_JUST = 1 };
typedef struct { uint8_t tag; int64_t value; } sr_maybe_int;
|}

(* A unit argument has no C value: a function of only unit takes void. *)
let c_arguments binding = List.filter (( <> ) Unit) binding.arguments

(* Each binding with its own C symbol, the first of those that share one. *)
let distinct bindings =
  let seen = Hashtbl.create 16 in
  List.filter
    (fun binding ->
      let fresh = not (Hashtbl.mem seen binding.symbol) in
      Hashtbl.replace seen binding.symbol ();
      fresh)
    bindings

(* Declared after the real header or the host adapter, so that the C
   compiler rejects a binding whose type disagrees with the definition. A
   host adapter is static: every unit of a split native build has its own. *)
let prototypes bindings =
  String.concat ""
    (List.map
       (fun binding ->
         Printf.sprintf "%s%s %s(%s);\n"
           (if String.starts_with ~prefix:"sr_host_" binding.symbol then
              "static "
            else "")
           (c_type binding.result) binding.symbol
           (match c_arguments binding with
           | [] -> "void"
           | shapes -> String.concat ", " (List.map c_argument shapes)))
       (distinct bindings))

(* A group's C adapters, if it needs any, are runtime/host/<group>.c. *)
let adapter group = String.lowercase_ascii group ^ ".c"
let stub_name binding = "sari_foreign_" ^ binding.symbol

(* An OCaml allocation failure ends the run, so the text needs no cleanup
   on that path. *)
let interp_conversions =
  {|static value sari_foreign_text(sr_owned_text out) {
  if (out.len && !out.data) caml_raise_out_of_memory();
  value text = caml_alloc_initialized_string(out.len, out.len ? out.data : "");
  free(out.data);
  return text;
}

static value sari_foreign_maybe_int(sr_maybe_int out) {
  if (out.tag == SR_FOREIGN_NOTHING) return Val_none;
  if (out.tag != SR_FOREIGN_JUST)
    caml_failwith("a foreign function returned an invalid Maybe tag");
  return caml_alloc_some(caml_copy_int64(out.value));
}
|}

(* An OCaml stub reads its arguments before it allocates its result, so it
   holds no value across an allocation and needs no roots. *)
let interp_stubs bindings =
  let stub binding =
    let parameters =
      List.mapi (fun i _ -> Printf.sprintf "value a%d" i) binding.arguments
    in
    let arguments =
      List.concat
        (List.mapi
           (fun i shape ->
             match shape with
             | Int -> [ Printf.sprintf "Int64_val(a%d)" i ]
             | Float -> [ Printf.sprintf "Double_val(a%d)" i ]
             | Bool -> [ Printf.sprintf "Bool_val(a%d)" i ]
             | Unit -> []
             | Text | Bytes | Maybe _ -> [ c_argument shape ])
           binding.arguments)
    in
    let return_ call =
      match binding.result with
      | Int -> "return caml_copy_int64(" ^ call ^ ")"
      | Float -> "return caml_copy_double(" ^ call ^ ")"
      | Bool -> "return Val_bool(" ^ call ^ ")"
      | Unit -> call ^ ";\n  return Val_unit"
      | Text -> "return sari_foreign_text(" ^ call ^ ")"
      | Maybe Int -> "return sari_foreign_maybe_int(" ^ call ^ ")"
      | (Bytes | Maybe _) as shape -> c_type shape
    in
    let body =
      match binding.trust with
      | Trusted_pure ->
          return_
            (Printf.sprintf "%s(%s)" binding.symbol
               (String.concat ", " arguments))
      | Operation _ ->
          (* An operation may block, as a sleep does, so it runs outside
             the OCaml runtime lock, on arguments already read into C. *)
          let shapes = List.filter (( <> ) Unit) binding.arguments in
          let locals = List.mapi (fun i _ -> Printf.sprintf "x%d" i) shapes in
          let call =
            Printf.sprintf "%s(%s)" binding.symbol (String.concat ", " locals)
          in
          String.concat ""
            (List.map2
               (fun (shape, local) argument ->
                 Printf.sprintf "%s %s = %s;\n  " (c_argument shape) local
                   argument)
               (List.combine shapes locals)
               arguments
            @ [
                "caml_enter_blocking_section();\n  ";
                (if binding.result = Unit then call ^ ";\n  "
                 else
                   Printf.sprintf "%s r = %s;\n  " (c_type binding.result) call);
                "caml_leave_blocking_section();\n  ";
                (if binding.result = Unit then "return Val_unit"
                 else return_ "r");
              ])
    in
    Printf.sprintf "value %s(%s) {\n  %s;\n}\n" (stub_name binding)
      (String.concat ", " parameters)
      body
  in
  let adapters =
    List.sort_uniq String.compare
      (List.map (fun { group; _ } -> adapter group) bindings)
  in
  let bindings = distinct (List.map (fun { binding; _ } -> binding) bindings) in
  String.concat ""
    ([
       "#define CAML_NAME_SPACE\n";
       "#include <caml/alloc.h>\n";
       "#include <caml/fail.h>\n";
       "#include <caml/mlvalues.h>\n";
       "#include <caml/signals.h>\n";
       abi;
     ]
    @ List.map (Printf.sprintf "#include \"%s\"\n") adapters
    @ [ prototypes bindings; interp_conversions ]
    @ List.map stub bindings)

let ocaml_type = function
  | Int -> "int64"
  | Float -> "float"
  | Bool -> "bool"
  | Unit -> "unit"
  | Text -> "string"
  | Maybe Int -> "int64 option"
  | (Bytes | Maybe _) as shape -> c_type shape

(* The interpreter's function of each binding, by its Sari name. *)
let interp_table bindings =
  let bindings = List.map (fun { binding; _ } -> binding) bindings in
  let external_ binding =
    (* shortcut: an external of more than 5 arguments also needs a bytecode
       stub; generate one when a binding takes that many. *)
    if List.length binding.arguments > 5 then
      failwith (binding.symbol ^ " takes more than 5 arguments");
    Printf.sprintf "external c_%s : %s = %S\n" binding.symbol
      (String.concat " -> "
         (List.map ocaml_type (binding.arguments @ [ binding.result ])))
      (stub_name binding)
  in
  let entry binding =
    let parameters =
      List.mapi
        (fun i shape -> if shape = Unit then "_" else Printf.sprintf "a%d" i)
        binding.arguments
    in
    let arguments =
      List.mapi
        (fun i shape ->
          match shape with
          | Int -> Printf.sprintf "(Primitives.int a%d)" i
          | Float -> Printf.sprintf "(Primitives.float a%d)" i
          | Bool -> Printf.sprintf "(truth a%d)" i
          | Unit -> "()"
          | Text | Bytes | Maybe _ -> c_argument shape)
        binding.arguments
    in
    let call =
      Printf.sprintf "c_%s %s" binding.symbol (String.concat " " arguments)
    in
    Printf.sprintf
      "    ( %S,\n\
      \      Function\n\
      \        ( %d,\n\
      \          function\n\
      \          | [ %s ] -> Done (%s)\n\
      \          | _ -> assert false ) );\n"
      binding.id
      (List.length binding.arguments)
      (String.concat "; " parameters)
      (match binding.result with
      | Int -> "Int (" ^ call ^ ")"
      | Float -> "Float (" ^ call ^ ")"
      | Bool -> "bool (" ^ call ^ ")"
      | Unit -> call ^ "; Unit"
      | Text -> Printf.sprintf "checked_text %S (%s)" binding.symbol call
      | Maybe Int -> "Primitives.maybe (fun n -> Int n) (" ^ call ^ ")"
      | (Bytes | Maybe _) as shape -> c_type shape)
  in
  String.concat ""
    ("open Value\n\n"
     :: "let checked_text symbol text =\n\
        \  if String.is_valid_utf_8 text then Text text\n\
        \  else failwith (symbol ^ \" returned invalid UTF-8\")\n\n"
     :: List.map external_ (distinct bindings)
    @ [ "\nlet functions =\n  [\n" ]
    @ List.map entry bindings @ [ "  ]\n" ])

(* A provider's entry: a function [R => () -> C] whose only equation gives
   a handler literal of the standard capability [C] over the provider's own
   foreign capability [R]. Each standard capability has at most one. *)
type entry = { capability : Typed.id; provider : string; function_ : Typed.id }

let provider_prefix = "<host>."

let rec handler_literal (body : Typed.expression) =
  match body.kind with
  | Handler { capability; operations } -> Some (capability, operations)
  | Block [ Expression body ] -> handler_literal body
  | _ -> None

let entries (modules : Typed.module_ list) =
  let found = Hashtbl.create 8 in
  let standard_capability id =
    List.exists
      (fun (m : Typed.module_) ->
        (not (String.starts_with ~prefix:provider_prefix m.name))
        && List.exists
             (function Typed.Capability c -> c.name = id | _ -> false)
             m.declarations)
      modules
  in
  let entry provider (module_ : Typed.module_) = function
    | Typed.Function { name; implicits = [ raw ]; clauses; type_ }
      when List.exists
             (fun (b : Foreign_binding.t) -> b.trust = Operation raw)
             module_.foreign -> (
        match Types.zonk type_ with
        | Types.Arrow (Con "()", Con capability)
          when standard_capability capability ->
            let literal =
              match clauses with
              | [ { parameters = [ Typed.Unit ]; body } ] -> (
                  match handler_literal body with
                  | Some (handled, _) -> handled = capability
                  | None -> false)
              | _ -> false
            in
            if not literal then
              failwith
                (Printf.sprintf "provider for %s must be a handler literal"
                   capability);
            if Hashtbl.mem found capability then
              failwith ("two providers for " ^ capability);
            Hashtbl.add found capability
              { capability; provider; function_ = name }
        | _ -> ())
    | _ -> ()
  in
  List.iter
    (fun (m : Typed.module_) ->
      if String.starts_with ~prefix:provider_prefix m.name then
        let provider =
          String.sub m.name
            (String.length provider_prefix)
            (String.length m.name - String.length provider_prefix)
        in
        List.iter (entry provider m) m.declarations)
    modules;
  Hashtbl.fold (fun _ entry all -> entry :: all) found []
  |> List.sort (fun a b -> String.compare a.capability b.capability)

(* The OCaml module of the embedded providers: their sources, and the entry
   of each standard capability they implement. *)
let host roots modules =
  let sources =
    List.filter_map
      (function
        | Loader.Provider (name, source) -> Some (name, source) | _ -> None)
      roots
  in
  String.concat ""
    ("let sources =\n  [\n"
     :: List.map
          (fun (name, source) -> Printf.sprintf "    (%S, %S);\n" name source)
          sources
    @ [
        "  ]\n\n\
         (* Each standard capability's provider and entry. *)\n\
         let entries =\n\
        \  [\n";
      ]
    @ List.map
        (fun { capability; provider; function_ } ->
          Printf.sprintf "    (%S, (%S, %S));\n" capability provider function_)
        (entries modules)
    @ [ "  ]\n" ])

let generate ~grants roots =
  let checked = Program.providers roots in
  let sources path =
    List.find_map
      (fun (file, source, _) ->
        if file = path then Some (Report.index source) else None)
      checked.files
  in
  let errors =
    List.concat_map
      (fun (path, _, errors) ->
        List.map (Report.diagnostic ~render:Report.short ~sources ~path) errors)
      checked.files
  in
  if errors <> [] then (
    List.iter prerr_string errors;
    exit 1);
  match
    let bindings = schema ~grants checked.modules in
    match Sys.argv with
    | [| _ |] | [| _; "inventory" |] ->
        List.iter (write stdout) bindings;
        ""
    | [| _; "stubs" |] -> interp_stubs bindings
    | [| _; "table" |] -> interp_table bindings
    | [| _; "abi" |] -> abi
    | [| _; "host" |] -> host roots checked.modules
    | _ -> failwith "usage: generate [inventory | stubs | table | abi | host]"
  with
  | generated -> print_string generated
  | exception Failure message ->
      prerr_endline message;
      exit 1
