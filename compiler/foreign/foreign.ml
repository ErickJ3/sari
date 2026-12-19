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

let provider_prefix = "<host>."

(* <host>.Files.Failure is sr_files_failure, and a Result of Bytes or of
   Failure is sr_result_bytes_files_failure. *)
let rec c_name shape =
  let suffix item =
    let name = c_name item in
    String.sub name 3 (String.length name - 3)
  in
  match shape with
  | Sum { name; _ } | Product { name = Some name; _ } ->
      let local =
        if String.starts_with ~prefix:provider_prefix name then
          String.sub name
            (String.length provider_prefix)
            (String.length name - String.length provider_prefix)
        else name
      in
      "sr_"
      ^ String.lowercase_ascii
          (String.map (function '.' -> '_' | c -> c) local)
  | Vector ((Sum _ | Product _) as item) -> "sr_vector_" ^ suffix item
  | Vector item -> "sr_vector_" ^ String.lowercase_ascii (show_shape item)
  | Product { fields; _ } ->
      "sr_tuple_"
      ^ String.concat "_"
          (List.map
             (fun (_, item) -> String.lowercase_ascii (show_shape item))
             fields)
  | Result (ok, error) ->
      let ok =
        match ok with
        | Unit -> "unit"
        | Vector _ | Product _ -> suffix ok
        | ok -> String.lowercase_ascii (show_shape ok)
      in
      "sr_result_" ^ ok ^ "_" ^ suffix error
  | shape -> invalid_arg ("Foreign.c_name: " ^ show_shape shape)

let c_type = function
  | Int -> "int64_t"
  | Float -> "double"
  | Bool -> "_Bool"
  | Unit -> "void"
  | Text | Maybe Text -> "sr_owned_text"
  | Bytes | Maybe Bytes -> "sr_owned_bytes"
  | Maybe Int -> "sr_maybe_int"
  | (Result _ | Sum _ | Vector _ | Product _) as shape -> c_name shape
  | Maybe _ as shape ->
      failwith (show_shape shape ^ " cannot cross the C boundary yet")

let c_argument = function
  | Text -> "sr_in_text"
  | Bytes -> "sr_in_bytes"
  | Vector Text -> "sr_in_texts"
  | (Maybe _ | Result _ | Sum _ | Vector _ | Product _) as shape ->
      failwith (show_shape shape ^ " cannot be a foreign argument yet")
  | shape -> c_type shape

(* The C types of what is not a scalar, shared by the host adapters and
   both backends' wrappers.

   An argument text or bytes is a view that the adapter may read during the
   call only. It has no terminating zero byte, and the adapter keeps no
   pointer into it.

   A result buffer is the receiver's, which frees it with free(). NULL data
   with a zero length is the empty text or bytes, or Nothing for a Maybe;
   with a nonzero length, the adapter could not allocate. A Just has data,
   even when empty. *)
let abi =
  {|#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#ifdef SR_SINGLE_UNIT
#define SR_HOST static
#else
#define SR_HOST
#endif
typedef struct { const char *data; size_t len; } sr_in_text;
typedef struct { const sr_in_text *data; size_t len; } sr_in_texts;
typedef struct { const unsigned char *data; size_t len; } sr_in_bytes;
typedef struct { char *data; size_t len; } sr_owned_text;
typedef struct { unsigned char *data; size_t len; } sr_owned_bytes;
enum { SR_FOREIGN_NOTHING = 0, SR_FOREIGN_JUST = 1 };
typedef struct { uint8_t tag; int64_t value; } sr_maybe_int;
enum { SR_FOREIGN_OK = 0, SR_FOREIGN_ERR = 1 };
enum { SR_FOREIGN_NO_MEMORY = 1, SR_FOREIGN_BAD_TAG, SR_FOREIGN_BAD_TEXT };
|}

let composites bindings =
  let rec add found = function
    | (Vector _ | Product _ | Sum _ | Result _) as shape ->
        let found =
          match shape with
          | Vector item -> add found item
          | Sum { cases; _ } ->
              List.fold_left add found (List.filter_map snd cases)
          | Result (ok, error) -> add (add found ok) error
          | _ -> found
        in
        if List.mem shape found then found else found @ [ shape ]
    | _ -> found
  in
  List.fold_left (fun found binding -> add found binding.result) [] bindings

let outputs bindings =
  List.map (fun binding -> binding.result) bindings
  |> List.sort_uniq compare
  |> List.filter (function
    | Vector _ | Product _ | Result _ | Sum _ -> true
    | _ -> false)

let case_tag sum case = String.uppercase_ascii (c_name sum ^ "_" ^ case)
let case_field = String.uncapitalize_ascii

(* The fields of a composite, each with its shape and C type. *)
let fields = function
  | Product { fields; _ } -> fields
  | Sum { cases; _ } ->
      List.filter_map
        (fun (case, field) ->
          Option.map (fun shape -> (case_field case, shape)) field)
        cases
  | Result (ok, error) ->
      (if ok = Unit then [] else [ ("ok", ok) ]) @ [ ("err", error) ]
  | _ -> []

(* The C type of each sum and result, shared by the adapters and both
   backends' wrappers. A sum is its case's tag, in the order the type
   declares its cases, and a field for each case that has one; a result is
   SR_FOREIGN_OK or SR_FOREIGN_ERR and a field for each side. The adapter
   zeroes the fields of the cases it does not return, so that disposing of
   a value frees every buffer in it whatever its tag. *)
let type_definitions bindings =
  let composite shape =
    let name = c_name shape in
    let fields = fields shape in
    let enum =
      match shape with
      | Sum { cases; _ } ->
          Printf.sprintf "enum { %s };\n"
            (String.concat ", "
               (List.mapi
                  (fun index (case, _) ->
                    Printf.sprintf "%s = %d" (case_tag shape case) index)
                  cases))
      | _ -> ""
    in
    let dispose (field, shape) =
      match shape with
      | Text | Bytes -> [ Printf.sprintf "free(v->%s.data);" field ]
      | Vector _ | Product _ | Sum _ ->
          [ Printf.sprintf "%s_dispose(&v->%s);" (c_name shape) field ]
      | _ -> []
    in
    match shape with
    | Vector item ->
        let each =
          match item with
          | Sum _ | Product _ ->
              Printf.sprintf
                "if (v->data && v->len <= SIZE_MAX / sizeof *v->data)\n\
                \    for (size_t i = 0; i < v->len; i++) \
                 %s_dispose(&v->data[i]);\n\
                \  "
                (c_name item)
          | _ -> ""
        in
        Printf.sprintf
          "typedef struct { %s *data; size_t len; } %s;\n\
           static inline void %s_dispose(%s *v) {\n\
          \  %sfree(v->data);\n\
           }\n"
          (c_type item) name name name each
    | _ ->
        Printf.sprintf
          "%stypedef struct {\n\
           %s%s} %s;\n\
           static inline void %s_dispose(%s *v) {\n\
          \  %s\n\
           }\n"
          enum
          (match shape with Product _ -> "" | _ -> "  uint8_t tag;\n")
          (String.concat ""
             (List.map
                (fun (field, shape) ->
                  Printf.sprintf "  %s %s;\n" (c_type shape) field)
                fields))
          name name name
          (String.concat "\n  "
             (match List.concat_map dispose fields with
             | [] -> [ "(void)v;" ]
             | lines -> lines))
  in
  List.map (fun shape -> (c_name shape, composite shape)) (composites bindings)

let types bindings = String.concat "" (List.map snd (type_definitions bindings))

(* Whether a composite returned by an adapter can be converted: 0, or
   SR_FOREIGN_NO_MEMORY, SR_FOREIGN_BAD_TAG or SR_FOREIGN_BAD_TEXT. Each
   backend defines sr_foreign_check_text and sr_foreign_check_bytes. *)
let checks bindings =
  let check shape =
    let field_check field = function
      | Text -> Printf.sprintf "sr_foreign_check_text(v->%s)" field
      | Bytes -> Printf.sprintf "sr_foreign_check_bytes(v->%s)" field
      | (Product _ | Vector _ | Sum _) as sum ->
          Printf.sprintf "%s_check(&v->%s)" (c_name sum) field
      | _ -> "0"
    in
    let name = c_name shape in
    let checked field item =
      match field_check field item with
      | "0" -> ""
      | expr ->
          Printf.sprintf "  { int error = %s; if (error) return error; }\n" expr
    in
    match shape with
    | Product { fields; _ } ->
        Printf.sprintf
          "static int %s_check(const %s *v) {\n  (void)v;\n%s  return 0;\n}\n"
          name name
          (String.concat ""
             (List.map (fun (field, item) -> checked field item) fields))
    | Vector item ->
        let each = checked "data[i]" item in
        Printf.sprintf
          "static int %s_check(const %s *v) {\n\
          \  if ((v->len && !v->data) || v->len > SIZE_MAX / sizeof *v->data) \
           return SR_FOREIGN_NO_MEMORY;\n\
           %s  return 0;\n\
           }\n"
          name name
          (if each = "" then ""
           else "  for (size_t i = 0; i < v->len; i++)\n  " ^ each)
    | _ ->
        let cases =
          match shape with
          | Sum { cases; _ } ->
              List.map
                (fun (case, field) ->
                  ( case_tag shape case,
                    match field with
                    | Some field -> field_check (case_field case) field
                    | None -> "0" ))
                cases
          | Result (ok, error) ->
              [
                ("SR_FOREIGN_OK", field_check "ok" ok);
                ("SR_FOREIGN_ERR", field_check "err" error);
              ]
          | _ -> []
        in
        Printf.sprintf
          "static int %s_check(const %s *v) {\n\
          \  switch (v->tag) {\n\
           %s  default: return SR_FOREIGN_BAD_TAG;\n\
          \  }\n\
           }\n"
          (c_name shape) (c_name shape)
          (String.concat ""
             (List.map
                (fun (tag, check) ->
                  Printf.sprintf "  case %s: return %s;\n" tag check)
                cases))
  in
  String.concat "" (List.map check (composites bindings))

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

let prototypes bindings =
  String.concat ""
    (List.map
       (fun binding ->
         Printf.sprintf "%s%s %s(%s);\n"
           (if String.starts_with ~prefix:"sr_host_" binding.symbol then
              "SR_HOST "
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

(* An OCaml allocation failure ends the run, so the buffer needs no cleanup
   on that path. Text and bytes are both OCaml strings. Each conversion
   serves the results listed with it. *)
let interp_conversions =
  [
    ( [ Text; Bytes; Maybe Text; Maybe Bytes ],
      {|static value sari_foreign_string(void *data, size_t len) {
  if (len && !data) caml_raise_out_of_memory();
  value string = caml_alloc_initialized_string(len, len ? data : "");
  free(data);
  return string;
}
|}
    );
    ( [ Maybe Text; Maybe Bytes ],
      {|static value sari_foreign_maybe_string(void *data, size_t len) {
  if (!data && !len) return Val_none;
  return caml_alloc_some(sari_foreign_string(data, len));
}
|}
    );
    ( [ Text ],
      {|static value sari_foreign_text(sr_owned_text out) {
  return sari_foreign_string(out.data, out.len);
}
|}
    );
    ( [ Bytes ],
      {|static value sari_foreign_bytes(sr_owned_bytes out) {
  return sari_foreign_string(out.data, out.len);
}
|}
    );
    ( [ Maybe Text ],
      {|static value sari_foreign_maybe_text(sr_owned_text out) {
  return sari_foreign_maybe_string(out.data, out.len);
}
|}
    );
    ( [ Maybe Bytes ],
      {|static value sari_foreign_maybe_bytes(sr_owned_bytes out) {
  return sari_foreign_maybe_string(out.data, out.len);
}
|}
    );
    ( [ Maybe Int ],
      {|static value sari_foreign_maybe_int(sr_maybe_int out) {
  if (out.tag == SR_FOREIGN_NOTHING) return Val_none;
  if (out.tag != SR_FOREIGN_JUST)
    caml_failwith("a foreign function returned an invalid Maybe tag");
  return caml_alloc_some(caml_copy_int64(out.value));
}
|}
    );
  ]

(* The OCaml value of a sum is a value of a variant type of the same cases,
   declared by [interp_table]; of a result, an OCaml result. They are built
   from a composite that passed its check, and the stub of the result
   disposes of the composite on every path before it returns or raises. *)
let interp_composites bindings =
  let payload source = function
    | Int -> Printf.sprintf "caml_copy_int64(%s)" source
    | Float -> Printf.sprintf "caml_copy_double(%s)" source
    | Bool -> Printf.sprintf "Val_bool(%s)" source
    | Unit -> "Val_unit"
    | Text | Bytes ->
        Printf.sprintf "sari_foreign_copy(%s.data, %s.len)" source source
    | (Product _ | Vector _ | Sum _) as sum ->
        Printf.sprintf "sari_build_%s(&%s)" (c_name sum) source
    | shape -> invalid_arg ("Foreign.interp_composites: " ^ show_shape shape)
  in
  let block tag field =
    Printf.sprintf
      "field = %s;\n\
      \    block = caml_alloc(1, %s);\n\
      \    Store_field(block, 0, field);\n\
      \    CAMLreturn(block);\n"
      field tag
  in
  let build = function
    | Sum { cases; _ } as sum ->
        let constant = ref 0 and boxed = ref 0 in
        let case (name, field) =
          let counter = if field = None then constant else boxed in
          let index = !counter in
          incr counter;
          Printf.sprintf "  case %s:\n    %s" (case_tag sum name)
            (match field with
            | None -> Printf.sprintf "CAMLreturn(Val_int(%d));\n" index
            | Some shape ->
                block (string_of_int index)
                  (payload ("v->" ^ case_field name) shape))
        in
        Printf.sprintf
          "static value sari_build_%s(const %s *v) {\n\
          \  CAMLparam0();\n\
          \  CAMLlocal2(block, field);\n\
          \  switch (v->tag) {\n\
           %s  default: CAMLreturn(Val_unit);\n\
          \  }\n\
           }\n"
          (c_name sum) (c_name sum)
          (String.concat "" (List.map case cases))
    | Vector item as shape ->
        Printf.sprintf
          "static value sari_build_%s(const %s *v) {\n\
          \  CAMLparam0();\n\
          \  CAMLlocal3(list, cell, field);\n\
          \  list = Val_emptylist;\n\
          \  for (size_t i = v->len; i > 0; i--) {\n\
          \    field = %s;\n\
          \    cell = caml_alloc(2, 0);\n\
          \    Store_field(cell, 0, field);\n\
          \    Store_field(cell, 1, list);\n\
          \    list = cell;\n\
          \  }\n\
          \  CAMLreturn(list);\n\
           }\n"
          (c_name shape) (c_name shape)
          (payload "v->data[i-1]" item)
    | Product { fields; _ } as shape ->
        Printf.sprintf
          "static value sari_build_%s(const %s *v) {\n\
          \  CAMLparam0();\n\
          \  CAMLlocal2(block, field);\n\
          \  block = caml_alloc(%d, 0);\n\
           %s  CAMLreturn(block);\n\
           }\n"
          (c_name shape) (c_name shape) (List.length fields)
          (String.concat ""
             (List.mapi
                (fun i (field, item) ->
                  Printf.sprintf
                    "  field = %s;\n  Store_field(block, %d, field);\n"
                    (payload ("v->" ^ field) item)
                    i)
                fields))
    | Result (ok, error) as shape ->
        Printf.sprintf
          "static value sari_build_%s(const %s *v) {\n\
          \  CAMLparam0();\n\
          \  CAMLlocal2(block, field);\n\
          \  field = v->tag == SR_FOREIGN_OK ? %s : %s;\n\
          \  block = caml_alloc(1, v->tag);\n\
          \  Store_field(block, 0, field);\n\
          \  CAMLreturn(block);\n\
           }\n"
          (c_name shape) (c_name shape) (payload "v->ok" ok)
          (payload "v->err" error)
    | _ -> ""
  in
  let convert shape =
    let name = c_name shape in
    Printf.sprintf
      "static void sari_finalize_%s(value guard) {\n\
      \  %s_dispose((void *)Data_custom_val(guard));\n\
       }\n\
       static struct custom_operations sari_guard_%s = {\n\
      \  .identifier = \"sari.%s\", .finalize = sari_finalize_%s\n\
       };\n\
       static value sari_foreign_%s(value guard, %s r) {\n\
      \  CAMLparam1(guard);\n\
      \  int defect = %s_check(&r);\n\
      \  memcpy(Data_custom_val(guard), &r, sizeof r);\n\
      \  value block = defect ? Val_unit : sari_build_%s(&r);\n\
      \  %s_dispose(&r);\n\
      \  memset(Data_custom_val(guard), 0, sizeof r);\n\
      \  if (defect == SR_FOREIGN_NO_MEMORY) caml_raise_out_of_memory();\n\
      \  if (defect) caml_failwith(\"a foreign function returned an invalid \
       tag\");\n\
      \  CAMLreturn(block);\n\
       }\n"
      name name name name name name name name name name
  in
  match composites bindings with
  | [] -> []
  | shapes ->
      {|static int sr_foreign_check_text(sr_owned_text t) {
  return t.len && !t.data ? SR_FOREIGN_NO_MEMORY : 0;
}
static int sr_foreign_check_bytes(sr_owned_bytes b) {
  return b.len && !b.data ? SR_FOREIGN_NO_MEMORY : 0;
}
static value sari_foreign_copy(const void *data, size_t len) {
  return caml_alloc_initialized_string(len, len ? data : "");
}
|}
      :: checks bindings :: List.map build shapes
      @ List.map convert (outputs bindings)

(* The conversions that some binding's result needs, in their order. *)
let used_conversions conversions results =
  List.filter_map
    (fun (served, code) ->
      if List.exists (fun result -> List.mem result served) results then
        Some code
      else None)
    conversions

let copy_arguments strings vectors =
  if strings = [] && vectors = [] then ""
  else
    let out = Buffer.create 512 in
    let line fmt = Printf.bprintf out (fmt ^^ "\n  ") in
    line "size_t size = 1;";
    List.iter
      (fun i ->
        line "if (n%d > SIZE_MAX - size) caml_raise_out_of_memory();" i;
        line "size += n%d;" i)
      strings;
    List.iter
      (fun i ->
        line "size_t n%d = 0;" i;
        line "for (value l = a%d; l != Val_emptylist; l = Field(l, 1)) {" i;
        line "  size_t len = caml_string_length(Field(l, 0));";
        line "  if (len > SIZE_MAX - size) caml_raise_out_of_memory();";
        line "  size += len;";
        line
          "  if (sizeof(sr_in_text) > SIZE_MAX - size) \
           caml_raise_out_of_memory();";
        line "  size += sizeof(sr_in_text);";
        line "  n%d++;" i;
        line "}")
      vectors;
    line "char *copy = malloc(size);";
    line "if (!copy) caml_raise_out_of_memory();";
    line "char *p = copy;";
    List.iter
      (fun i ->
        line "sr_in_text *items%d = (sr_in_text *)p;" i;
        line "sr_in_texts texts%d = {items%d, n%d};" i i i;
        line "p += n%d * sizeof(sr_in_text);" i)
      vectors;
    List.iter
      (fun i ->
        line "char *s%d = p;" i;
        line "memcpy(p, String_val(a%d), n%d);" i i;
        line "p += n%d;" i)
      strings;
    List.iter
      (fun i ->
        line "for (value l = a%d; l != Val_emptylist; l = Field(l, 1)) {" i;
        line "  value text = Field(l, 0);";
        line "  size_t len = caml_string_length(text);";
        line "  memcpy(p, String_val(text), len);";
        line "  *items%d++ = (sr_in_text){p, len};" i;
        line "  p += len;";
        line "}")
      vectors;
    Buffer.contents out

(* A text or bytes argument is an OCaml string, which the GC may move or
   free whenever the runtime lock is released, and OCaml cannot pin it. A
   pure binding keeps the lock and allocates nothing during the call, so it
   borrows the string itself. An operation releases the lock, so it borrows
   a copy of the strings in one malloc block, freed when the call returns. *)
let interp_stubs bindings =
  let stub binding =
    let parameters =
      List.mapi (fun i _ -> Printf.sprintf "value a%d" i) binding.arguments
    in
    let indexed = List.mapi (fun i shape -> (i, shape)) binding.arguments in
    let strings =
      List.filter_map
        (fun (i, shape) ->
          if shape = Text || shape = Bytes then Some i else None)
        indexed
    in
    let length i = Printf.sprintf "n%d" i in
    let arguments string =
      List.concat_map
        (fun (i, shape) ->
          match shape with
          | Int -> [ Printf.sprintf "Int64_val(a%d)" i ]
          | Float -> [ Printf.sprintf "Double_val(a%d)" i ]
          | Bool -> [ Printf.sprintf "Bool_val(a%d)" i ]
          | Unit -> []
          | Vector Text -> [ Printf.sprintf "texts%d" i ]
          | Text | Bytes ->
              [
                Printf.sprintf "(%s){(const void *)(%s), %s}" (c_argument shape)
                  (string i) (length i);
              ]
          | Maybe _ | Result _ | Sum _ | Vector _ | Product _ ->
              [ c_argument shape ])
        indexed
    in
    let lengths =
      String.concat ""
        (List.map
           (fun i ->
             Printf.sprintf "size_t %s = caml_string_length(a%d);\n  "
               (length i) i)
           strings)
    in
    let return_ call =
      match binding.result with
      | Int -> "return caml_copy_int64(" ^ call ^ ")"
      | Float -> "return caml_copy_double(" ^ call ^ ")"
      | Bool -> "return Val_bool(" ^ call ^ ")"
      | Unit -> call ^ ";\n  return Val_unit"
      | Text -> "return sari_foreign_text(" ^ call ^ ")"
      | Bytes -> "return sari_foreign_bytes(" ^ call ^ ")"
      | Maybe Text -> "return sari_foreign_maybe_text(" ^ call ^ ")"
      | Maybe Bytes -> "return sari_foreign_maybe_bytes(" ^ call ^ ")"
      | Maybe Int -> "return sari_foreign_maybe_int(" ^ call ^ ")"
      | (Product _ | Vector _ | Result _ | Sum _) as shape ->
          Printf.sprintf "CAMLreturn(sari_foreign_%s(guard, %s))" (c_name shape)
            call
      | Maybe _ as shape -> c_type shape
    in
    let guard =
      match binding.result with
      | (Product _ | Vector _ | Result _ | Sum _) as shape ->
          let name = c_name shape in
          Printf.sprintf
            "CAMLparam%d(%s);\n\
            \  CAMLlocal1(guard);\n\
            \  guard = caml_alloc_custom(&sari_guard_%s, sizeof(%s), 0, 1);\n\
            \  memset(Data_custom_val(guard), 0, sizeof(%s));\n\
            \  "
            (List.length indexed)
            (String.concat ", "
               (List.map (fun (i, _) -> Printf.sprintf "a%d" i) indexed))
            name name name
      | _ -> ""
    in
    let body =
      match binding.trust with
      | Trusted_pure ->
          lengths
          ^ return_
              (Printf.sprintf "%s(%s)" binding.symbol
                 (String.concat ", "
                    (arguments (Printf.sprintf "String_val(a%d)"))))
      | Operation _ ->
          (* An operation may block, as a sleep does, so it runs outside
             the OCaml runtime lock, on arguments already read into C. *)
          let vectors =
            List.filter_map
              (function i, Vector Text -> Some i | _ -> None)
              indexed
          in
          let offset i = Printf.sprintf "s%d" i in
          let copy = copy_arguments strings vectors in
          let free = if copy = "" then "" else "free(copy);\n  " in
          let shapes = List.filter (( <> ) Unit) binding.arguments in
          let locals = List.mapi (fun i _ -> Printf.sprintf "x%d" i) shapes in
          let call =
            Printf.sprintf "%s(%s)" binding.symbol (String.concat ", " locals)
          in
          String.concat ""
            (lengths :: copy
             :: List.map2
                  (fun (shape, local) argument ->
                    Printf.sprintf "%s %s = %s;\n  " (c_argument shape) local
                      argument)
                  (List.combine shapes locals)
                  (arguments offset)
            @ [
                "caml_enter_blocking_section();\n  ";
                (if binding.result = Unit then call ^ ";\n  "
                 else
                   Printf.sprintf "%s r = %s;\n  " (c_type binding.result) call);
                free;
                "caml_leave_blocking_section();\n  ";
                (if binding.result = Unit then "return Val_unit"
                 else return_ "r");
              ])
    in
    Printf.sprintf "value %s(%s) {\n  %s;\n}\n" (stub_name binding)
      (String.concat ", " parameters)
      (guard ^ body)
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
       "#include <caml/custom.h>\n";
       "#include <caml/fail.h>\n";
       "#include <caml/memory.h>\n";
       "#include <caml/mlvalues.h>\n";
       "#include <caml/signals.h>\n";
       "#include <stdlib.h>\n";
       "#include <string.h>\n";
       abi;
       types bindings;
     ]
    @ List.map (Printf.sprintf "#include \"%s\"\n") adapters
    @ prototypes bindings
      :: used_conversions interp_conversions
           (List.map (fun binding -> binding.result) bindings)
    @ interp_composites bindings @ List.map stub bindings)

let rec ocaml_type = function
  | Int -> "int64"
  | Float -> "float"
  | Bool -> "bool"
  | Unit -> "unit"
  | Text | Bytes -> "string"
  | Maybe Int -> "int64 option"
  | Maybe (Text | Bytes) -> "string option"
  | Result (ok, error) ->
      Printf.sprintf "(%s, %s) Stdlib.result" (ocaml_type ok) (ocaml_type error)
  | Vector item -> ocaml_type item ^ " list"
  | (Product _ | Sum _) as sum -> c_name sum
  | Maybe _ as shape -> c_type shape

(* An OCaml value of a flat shape as a Sari value. *)
let rec sari_value symbol source = function
  | Vector item ->
      Printf.sprintf "List (List.map (fun item -> %s) %s)"
        (sari_value symbol "item" item)
        source
  | Product _ as product ->
      Printf.sprintf "%s %s %s" (c_name product) symbol source
  | Int -> "Int " ^ source
  | Float -> "Float " ^ source
  | Bool -> "bool " ^ source
  | Unit -> "Unit"
  | Text -> Printf.sprintf "checked_text %s %s" symbol source
  | Bytes -> "Bytes " ^ source
  | Sum _ as sum -> Printf.sprintf "%s %s %s" (c_name sum) symbol source
  | shape -> invalid_arg ("Foreign.sari_value: " ^ show_shape shape)

(* The variant type of each sum, as the stubs build it, and its conversion
   to the Sari value. A Sari case may be named Ok, so results are matched
   as Stdlib.Ok and Stdlib.Error. *)
let interp_sums bindings =
  List.filter_map
    (function
      | Product { name; fields } as product ->
          let id = c_name product in
          let args = List.mapi (fun i _ -> "x" ^ string_of_int i) fields in
          let values =
            List.map2
              (fun arg (_, shape) -> sari_value "symbol" arg shape)
              args fields
          in
          let ctor = String.capitalize_ascii id in
          Some
            (Printf.sprintf
               "type %s = %s of %s\nlet %s %s (%s (%s)) = %s [ %s ]\n\n" id ctor
               (String.concat " * "
                  (List.map (fun (_, t) -> ocaml_type t) fields))
               id
               (if List.exists (fun (_, t) -> t = Text) fields then "symbol"
                else "_")
               ctor (String.concat ", " args)
               (match name with
               | None -> "Tuple"
               | Some name ->
                   Printf.sprintf "std %S %d" name (List.length fields))
               (String.concat "; " values))
      | Sum { name; cases } as sum ->
          let constructor case = Globals.module_of name ^ "." ^ case in
          let needs_symbol = function
            | _, Some (Text | Product _) -> true
            | _ -> false
          in
          Some
            (Printf.sprintf "type %s = %s\n\nlet %s %s = function\n%s\n"
               (c_name sum)
               (String.concat " | "
                  (List.map
                     (fun (case, field) ->
                       match field with
                       | None -> case
                       | Some shape -> case ^ " of " ^ ocaml_type shape)
                     cases))
               (c_name sum)
               (if List.exists needs_symbol cases then "symbol" else "_")
               (String.concat ""
                  (List.map
                     (fun (case, field) ->
                       match field with
                       | None ->
                           Printf.sprintf "  | %s -> std %S 0 []\n" case
                             (constructor case)
                       | Some shape ->
                           Printf.sprintf "  | %s x -> std %S 1 [ %s ]\n" case
                             (constructor case)
                             (sari_value "symbol" "x" shape))
                     cases)))
      | _ -> None)
    (composites bindings)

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
          | Text -> Printf.sprintf "(Primitives.text a%d)" i
          | Bytes -> Printf.sprintf "(Primitives.bytes a%d)" i
          | Vector Text ->
              Printf.sprintf "(List.map Primitives.text (Primitives.list a%d))"
                i
          | Maybe _ | Result _ | Sum _ | Vector _ | Product _ ->
              c_argument shape)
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
      | Bytes -> "Bytes (" ^ call ^ ")"
      | Maybe Int -> "Primitives.maybe (fun n -> Int n) (" ^ call ^ ")"
      | Maybe Text ->
          Printf.sprintf "Primitives.maybe (checked_text %S) (%s)"
            binding.symbol call
      | Maybe Bytes -> "Primitives.maybe (fun s -> Bytes s) (" ^ call ^ ")"
      | (Vector _ | Product _ | Sum _) as shape ->
          sari_value
            (Printf.sprintf "%S" binding.symbol)
            ("(" ^ call ^ ")")
            shape
      | Result (ok, error) ->
          let symbol = Printf.sprintf "%S" binding.symbol in
          Printf.sprintf
            "match %s with\n\
            \                 | Stdlib.Ok %s -> !ok (%s)\n\
            \                 | Stdlib.Error x -> !err (%s)"
            call
            (if ok = Unit then "()" else "x")
            (sari_value symbol "x" ok)
            (sari_value symbol "x" error)
      | Maybe _ as shape -> c_type shape)
  in
  String.concat ""
    ("open Value\n\n"
     :: "let checked_text symbol text =\n\
        \  if String.is_valid_utf_8 text then Text text\n\
        \  else failwith (symbol ^ \" returned invalid UTF-8\")\n\n"
     :: interp_sums bindings
    @ List.map external_ (distinct bindings)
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
   each standard capability they implement, the adapter file of each
   binding by its trust, and the C types that each adapter file's bindings
   return, by name. *)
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
    @ [ "  ]\n\nlet types =\n  [\n" ]
    @ List.map
        (fun adapter ->
          Printf.sprintf "    (%S, [ %s ]);\n" adapter
            (String.concat "; "
               (List.map
                  (fun (name, code) -> Printf.sprintf "(%S, %S)" name code)
                  (type_definitions
                     (List.filter_map
                        (fun { adapter = file; binding; _ } ->
                          if file = adapter then Some binding else None)
                        bindings)))))
        (List.sort_uniq String.compare
           (List.map (fun ({ adapter; _ } : binding) -> adapter) bindings))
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
