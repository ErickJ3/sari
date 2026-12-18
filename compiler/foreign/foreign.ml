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
  | (Text | Bytes) as shape ->
      failwith (show_shape shape ^ " cannot cross the C boundary yet")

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
           | shapes -> String.concat ", " (List.map c_type shapes)))
       (distinct bindings))

let pure bindings =
  List.filter (fun { binding; _ } -> binding.trust = Trusted_pure) bindings
  |> List.map (fun { binding; _ } -> binding)

let stub_name binding = "sari_foreign_" ^ binding.symbol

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
             | Text | Bytes -> [ c_type shape ])
           binding.arguments)
    in
    let call =
      Printf.sprintf "%s(%s)" binding.symbol (String.concat ", " arguments)
    in
    Printf.sprintf "value %s(%s) {\n  %s;\n}\n" (stub_name binding)
      (String.concat ", " parameters)
      (match binding.result with
      | Int -> "return caml_copy_int64(" ^ call ^ ")"
      | Float -> "return caml_copy_double(" ^ call ^ ")"
      | Bool -> "return Val_bool(" ^ call ^ ")"
      | Unit -> call ^ ";\n  return Val_unit"
      | Text | Bytes -> c_type binding.result)
  in
  let bindings = distinct (pure bindings) in
  String.concat ""
    ([
       "#define CAML_NAME_SPACE\n";
       "#include <caml/alloc.h>\n";
       "#include <caml/mlvalues.h>\n";
       "#include \"math.c\"\n";
       prototypes bindings;
     ]
    @ List.map stub bindings)

let ocaml_type = function
  | Int -> "int64"
  | Float -> "float"
  | Bool -> "bool"
  | Unit -> "unit"
  | (Text | Bytes) as shape -> c_type shape

(* The interpreter's function of each pure binding, by its Sari name. *)
let interp_table bindings =
  let bindings = pure bindings in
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
      List.mapi (fun i _ -> Printf.sprintf "a%d" i) binding.arguments
    in
    let arguments =
      List.mapi
        (fun i shape ->
          match shape with
          | Int -> Printf.sprintf "(Primitives.int a%d)" i
          | Float -> Printf.sprintf "(Primitives.float a%d)" i
          | Bool -> Printf.sprintf "(truth a%d)" i
          | Unit -> "()"
          | Text | Bytes -> c_type shape)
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
      | Text | Bytes -> c_type binding.result)
  in
  String.concat ""
    (("open Value\n\n" :: List.map external_ (distinct bindings))
    @ [ "\nlet functions =\n  [\n" ]
    @ List.map entry bindings @ [ "  ]\n" ])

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
    | _ -> failwith "usage: generate [inventory | stubs | table]"
  with
  | generated -> print_string generated
  | exception Failure message ->
      prerr_endline message;
      exit 1
