open Foreign_binding

type binding = { adapter : string; arity : int; binding : t }

(* An approved C symbol: who may bind it, at which type, and the file of
   runtime/host that defines or declares it. An adapter file may serve
   several capabilities. *)
type grant = { file : string; holder : trust; name : string; shapes : string }

let owner = function
  | Trusted_pure -> "trusted_pure"
  | Operation capability -> capability

(* One grant per line, [adapter owner symbol : type]; blank lines and lines
   starting with # are skipped. The adapter must be one of [adapters], and
   an owner may list a symbol once. *)
let grants ~adapters text =
  let seen = Hashtbl.create 16 in
  String.split_on_char '\n' text
  |> List.mapi (fun index line -> (index + 1, String.trim line))
  |> List.filter_map (fun (number, line) ->
      let malformed () =
        failwith
          (Printf.sprintf
             "bindings line %d: expected adapter, owner, symbol, ':' and type"
             number)
      in
      if line = "" || line.[0] = '#' then None
      else
        match String.split_on_char ':' line with
        | [ names; type_ ] when String.trim type_ <> "" -> (
            match List.filter (( <> ) "") (String.split_on_char ' ' names) with
            | [ adapter; owner; symbol ] ->
                if not (List.mem adapter adapters) then
                  failwith ("bindings: unknown adapter " ^ adapter);
                if Hashtbl.mem seen (owner, symbol) then
                  failwith ("bindings: " ^ symbol ^ " is listed twice");
                Hashtbl.add seen (owner, symbol) ();
                let trust =
                  if owner = "trusted_pure" then Trusted_pure
                  else Operation owner
                in
                Some
                  {
                    file = adapter;
                    holder = trust;
                    name = symbol;
                    shapes = String.trim type_;
                  }
            | _ -> malformed ())
        | _ -> malformed ())

let schema ~grants modules =
  let symbols = Hashtbl.create 16 in
  let declared = Hashtbl.create 16 in
  let normalize binding =
    let adapter =
      match
        List.find_opt
          (fun grant ->
            grant.holder = binding.trust && grant.name = binding.symbol)
          grants
      with
      | None ->
          failwith
            (binding.symbol ^ " is not approved for " ^ owner binding.trust)
      | Some grant
        when grant.shapes <> show_shapes (binding.arguments, binding.result) ->
          failwith (binding.symbol ^ " must have type " ^ grant.shapes)
      | Some grant ->
          Hashtbl.replace declared grant ();
          grant.file
    in
    let prototype = (binding.arguments, binding.result) in
    (match Hashtbl.find_opt symbols binding.symbol with
    | Some other when other <> prototype ->
        failwith ("incompatible bindings for " ^ binding.symbol)
    | _ -> Hashtbl.replace symbols binding.symbol prototype);
    { adapter; arity = List.length binding.arguments; binding }
  in
  let bindings =
    List.concat_map (fun (m : Typed.module_) -> m.foreign) modules
    |> List.sort (fun a b -> String.compare a.id b.id)
    |> List.map normalize
  in
  List.iter
    (fun grant ->
      if not (Hashtbl.mem declared grant) then
        failwith
          (Printf.sprintf "%s is approved for %s but nothing declares it"
             grant.name (owner grant.holder)))
    grants;
  bindings

let write channel { adapter; arity; binding } =
  let trust =
    match binding.trust with
    | Trusted_pure -> "trusted_pure"
    | Operation _ -> "capability"
  in
  Printf.fprintf channel "%s %s %s/%d : %s = %S\n" adapter trust binding.id
    arity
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

(* The adapter files that a native build includes: those of every pure
   binding, because the build plan is made before lowering finds the ones
   the program calls, and those of the operations of the given raw
   capabilities. The interpreter includes the adapters of every binding. *)
let native_adapters adapters ~raw =
  List.filter_map
    (fun (trust, adapter) ->
      match trust with
      | Trusted_pure -> Some adapter
      | Operation capability ->
          if List.mem capability raw then Some adapter else None)
    adapters
  |> List.sort_uniq String.compare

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
      (List.map (fun ({ adapter; _ } : binding) -> adapter) bindings)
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
   foreign capability [R], its raw capability. Each standard capability has
   at most one. *)
type entry = {
  capability : Typed.id;
  provider : string;
  function_ : Typed.id;
  raw : Typed.id;
}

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
              { capability; provider; function_ = name; raw }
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

(* The OCaml module of the embedded providers: their sources, the entry of
   each standard capability they implement, and the adapter file of each
   binding by its trust. *)
let host roots modules bindings =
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
         type entry = { provider : string; function_ : string; raw : string }\n\n\
         let entries =\n\
        \  [\n";
      ]
    @ List.map
        (fun { capability; provider; function_; raw } ->
          Printf.sprintf
            "    (%S, { provider = %S; function_ = %S; raw = %S });\n"
            capability provider function_ raw)
        (entries modules)
    @ [ "  ]\n\nlet adapters : (Foreign_binding.trust * string) list =\n  [\n" ]
    @ List.map
        (fun (trust, adapter) ->
          Printf.sprintf "    (%s, %S);\n"
            (match trust with
            | Trusted_pure -> "Trusted_pure"
            | Operation capability -> Printf.sprintf "Operation %S" capability)
            adapter)
        (List.sort_uniq compare
           (List.map
              (fun ({ adapter; binding; _ } : binding) ->
                (binding.trust, adapter))
              bindings))
    @ [ "  ]\n" ])

let generate ~adapters ~bindings:text roots =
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
    let bindings = schema ~grants:(grants ~adapters text) checked.modules in
    match Sys.argv with
    | [| _ |] | [| _; "inventory" |] ->
        List.iter (write stdout) bindings;
        ""
    | [| _; "stubs" |] -> interp_stubs bindings
    | [| _; "table" |] -> interp_table bindings
    | [| _; "abi" |] -> abi
    | [| _; "host" |] -> host roots checked.modules bindings
    | _ -> failwith "usage: generate [inventory | stubs | table | abi | host]"
  with
  | generated -> print_string generated
  | exception Failure message ->
      prerr_endline message;
      exit 1
