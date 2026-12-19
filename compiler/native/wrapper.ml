(* The C of the pure foreign bindings of a program. A saturated call runs a
   binding's scalar form on unboxed Int and Float values; a function value
   runs its boxed wrapper, which borrows its arguments like the runtime's
   primitives. *)

open Foreign_binding

let boxed binding = "sr_foreign_" ^ binding.symbol

let scalar = function
  | Int -> Some Ir.Int64
  | Float -> Some Ir.Double
  | Bool | Unit | Text | Bytes | Maybe _ | Result _ | Sum _ | Vector _
  | Product _ ->
      None

let direct binding =
  scalar binding.result <> None
  && List.for_all (fun shape -> scalar shape <> None) binding.arguments

(* The C function itself when it takes and returns only Int and Float, a
   helper over it otherwise. *)
let scalar_form binding =
  if direct binding then binding.symbol else boxed binding ^ "_scalar"

(* The name, argument scalars and result scalar that [Unbox] calls. *)
let form binding =
  (scalar_form binding, List.map scalar binding.arguments, scalar binding.result)

let c_type = function
  | Some Ir.Double -> "double"
  | Some Int64 -> "int64_t"
  | None -> "V"

let parameters kinds =
  String.concat ", "
    (List.mapi (fun i kind -> Printf.sprintf "%s a%d" (c_type kind) i) kinds)

let with_vectors binding call =
  let vectors =
    List.mapi (fun i shape -> (i, shape)) binding.arguments
    |> List.filter_map (function i, Vector Text -> Some i | _ -> None)
  in
  if vectors = [] then ("", call)
  else
    let out = Buffer.create 512 in
    let line fmt = Printf.bprintf out (fmt ^^ "\n  ") in
    line "\n  size_t count = 0;";
    List.iter
      (fun i ->
        line "for (V l = a%d; l != SR_NIL; l = SR_F(l, 1)) {" i;
        line
          "  if (count == SIZE_MAX / sizeof(sr_in_text)) sr_abort(\"sari: out \
           of memory\\n\");";
        line "  count++;";
        line "}")
      vectors;
    line "sr_in_text *items = malloc((count ? count : 1) * sizeof *items);";
    line "if (!items) sr_abort(\"sari: out of memory\\n\");";
    line "sr_in_text *p = items;";
    List.iter
      (fun i ->
        line "sr_in_texts texts%d = {p, 0};" i;
        line "for (V l = a%d; l != SR_NIL; l = SR_F(l, 1)) {" i;
        line "  V text = SR_F(l, 0);";
        line
          "  *p++ = (sr_in_text){sr_txt(text)->bytes, \
           (size_t)sr_txt(text)->len};";
        line "  texts%d.len++;" i;
        line "}")
      vectors;
    if binding.result = Unit then line "%s;" call
    else line "%s result = %s;" (Foreign.c_type binding.result) call;
    line "free(items);";
    (Buffer.contents out, if binding.result = Unit then "(void)0" else "result")

let helper binding =
  let arguments =
    List.concat
      (List.mapi
         (fun i shape ->
           match shape with
           | Int | Float -> [ Printf.sprintf "a%d" i ]
           | Bool -> [ Printf.sprintf "(a%d == SR_TRUE)" i ]
           | Unit -> []
           | Vector Text -> [ Printf.sprintf "texts%d" i ]
           | Text | Bytes ->
               [
                 Printf.sprintf
                   "(%s){(const void *)sr_txt(a%d)->bytes, \
                    (size_t)sr_txt(a%d)->len}"
                   (Foreign.c_argument shape) i i;
               ]
           | Maybe _ | Result _ | Sum _ | Vector _ | Product _ ->
               [ Foreign.c_argument shape ])
         binding.arguments)
  in
  let call =
    Printf.sprintf "%s(%s)" binding.symbol (String.concat ", " arguments)
  in
  let prepare, call = with_vectors binding call in
  Printf.sprintf "static %s %s(%s) { %sreturn %s; }\n"
    (c_type (scalar binding.result))
    (scalar_form binding)
    (parameters (List.map scalar binding.arguments))
    prepare
    (match binding.result with
    | Int | Float -> call
    | Bool -> "SR_BOOL(" ^ call ^ ")"
    | Unit -> "(" ^ call ^ ", SR_UNIT)"
    | Text -> "sr_foreign_text(" ^ call ^ ")"
    | Bytes -> "sr_foreign_bytes(" ^ call ^ ")"
    | Maybe Int -> "sr_foreign_maybe_int(" ^ call ^ ")"
    | Maybe Text -> "sr_foreign_maybe_text(" ^ call ^ ")"
    | Maybe Bytes -> "sr_foreign_maybe_bytes(" ^ call ^ ")"
    | (Product _ | Vector _ | Result _ | Sum _) as shape ->
        Printf.sprintf "sr_foreign_%s(%s)" (Foreign.c_name shape) call
    | Maybe _ as shape -> Foreign.c_type shape)

let wrapper binding =
  let arguments =
    List.mapi
      (fun i shape ->
        match scalar shape with
        | Some scalar -> Printf.sprintf "%s(a%d)" (Unbox.reader scalar) i
        | None -> Printf.sprintf "a%d" i)
      binding.arguments
  in
  let call =
    Printf.sprintf "%s(%s)" (scalar_form binding) (String.concat ", " arguments)
  in
  Printf.sprintf "static V %s(%s) { return %s; }\n" (boxed binding)
    (parameters (List.map (Fun.const None) binding.arguments))
    (match scalar binding.result with
    | Some scalar -> Printf.sprintf "%s(%s)" (Unbox.boxer scalar) call
    | None -> call)

(* A defect in an adapter's result aborts the run. Each conversion serves
   the results listed with it. *)
let conversions =
  [
    ( [ Text; Maybe Text ],
      {|static V sr_foreign_text(sr_owned_text out) {
  if (out.len && !out.data) sr_abort("sari: out of memory\n");
  if (!sr_valid_utf8((const unsigned char *)out.data, out.len)) {
    free(out.data);
    sr_abort("sari: a foreign function returned invalid UTF-8\n");
  }
  V text = sr_text_of(out.len ? out.data : "", out.len);
  free(out.data);
  return text;
}
|}
    );
    ( [ Maybe Int ],
      {|static V sr_foreign_maybe_int(sr_maybe_int out) {
  if (out.tag == SR_FOREIGN_NOTHING) return SR_ENUM(SR_TAG_NOTHING);
  if (out.tag != SR_FOREIGN_JUST)
    sr_abort("sari: a foreign function returned an invalid Maybe tag\n");
  return sr_just(sr_mkint(out.value));
}
|}
    );
    ( [ Maybe Text ],
      {|static V sr_foreign_maybe_text(sr_owned_text out) {
  if (!out.data && !out.len) return SR_ENUM(SR_TAG_NOTHING);
  return sr_just(sr_foreign_text(out));
}
|}
    );
    ( [ Bytes; Maybe Bytes ],
      {|static V sr_foreign_bytes(sr_owned_bytes out) {
  if (out.len && !out.data) sr_abort("sari: out of memory\n");
  V bytes = sr_text_of(out.len ? (const char *)out.data : "", out.len);
  ((sr_header *)bytes)->tag = SR_BYTES;
  free(out.data);
  return bytes;
}
|}
    );
    ( [ Maybe Bytes ],
      {|static V sr_foreign_maybe_bytes(sr_owned_bytes out) {
  if (!out.data && !out.len) return SR_ENUM(SR_TAG_NOTHING);
  return sr_just(sr_foreign_bytes(out));
}
|}
    );
  ]

(* A sum's Sari value has the tag of its case's position in the type, as
   the C tag does. A result checks its composite, builds the value, and
   disposes of the composite on every path before it returns or aborts. *)
let composites bindings =
  let payload source = function
    | Int -> Printf.sprintf "sr_mkint(%s)" source
    | Float -> Printf.sprintf "%s(%s)" (Unbox.boxer Ir.Double) source
    | Bool -> Printf.sprintf "SR_BOOL(%s)" source
    | Unit -> "SR_UNIT"
    | Text ->
        Printf.sprintf "sr_text_of(%s.len ? %s.data : \"\", %s.len)" source
          source source
    | Bytes -> Printf.sprintf "sr_foreign_copy_bytes(%s)" source
    | (Product _ | Vector _ | Sum _) as sum ->
        Printf.sprintf "sr_foreign_build_%s(&%s)" (Foreign.c_name sum) source
    | shape -> invalid_arg ("Wrapper.composites: " ^ show_shape shape)
  in
  let build = function
    | Sum { cases; _ } as sum ->
        Printf.sprintf
          "static V sr_foreign_build_%s(const %s *v) {\n\
          \  switch (v->tag) {\n\
           %s  default: return SR_UNIT;\n\
          \  }\n\
           }\n"
          (Foreign.c_name sum) (Foreign.c_name sum)
          (String.concat ""
             (List.mapi
                (fun index (case, field) ->
                  Printf.sprintf "  case %s: return %s;\n"
                    (Foreign.case_tag sum case)
                    (match field with
                    | None -> Printf.sprintf "SR_ENUM(%d)" index
                    | Some shape ->
                        Printf.sprintf "sr_unary(%d, %s)" index
                          (payload ("v->" ^ Foreign.case_field case) shape)))
                cases))
    | Vector item as shape ->
        Printf.sprintf
          "static V sr_foreign_build_%s(const %s *v) {\n\
          \  V list = SR_NIL;\n\
          \  for (size_t i = v->len; i > 0; i--)\n\
          \    list = sr_cons(0, %s, list);\n\
          \  return list;\n\
           }\n"
          (Foreign.c_name shape) (Foreign.c_name shape)
          (payload "v->data[i-1]" item)
    | Product { fields; _ } as shape ->
        Printf.sprintf
          "static V sr_foreign_build_%s(const %s *v) {\n\
          \  V product = sr_con(0, 0, %d);\n\
           %s  return product;\n\
           }\n"
          (Foreign.c_name shape) (Foreign.c_name shape) (List.length fields)
          (String.concat ""
             (List.mapi
                (fun i (field, item) ->
                  Printf.sprintf "  SR_F(product, %d) = %s;\n" i
                    (payload ("v->" ^ field) item))
                fields))
    | Result (ok, error) as result ->
        let name = Foreign.c_name result in
        Printf.sprintf
          "static V sr_foreign_build_%s(const %s *r) {\n\
          \  return r->tag == SR_FOREIGN_OK ? sr_unary(SR_TAG_OK, %s)\n\
          \             : sr_unary(SR_TAG_ERR, %s);\n\
           }\n"
          name name (payload "r->ok" ok) (payload "r->err" error)
    | _ -> ""
  in
  let convert shape =
    let name = Foreign.c_name shape in
    Printf.sprintf
      "static void sr_cleanup_%s(void *r) { %s_dispose(r); }\n\
       static V sr_foreign_%s(%s r) {\n\
      \  int defect = %s_check(&r);\n\
      \  sr_on_allocation_failure = sr_cleanup_%s;\n\
      \  sr_pending_result = &r;\n\
      \  V v = defect ? SR_UNIT : sr_foreign_build_%s(&r);\n\
      \  sr_pending_result = NULL;\n\
      \  %s_dispose(&r);\n\
      \  if (defect) sr_foreign_defect(defect);\n\
      \  return v;\n\
       }\n"
      name name name name name name name name
  in
  match Foreign.composites bindings with
  | [] -> []
  | shapes ->
      {|static int sr_foreign_check_text(sr_owned_text t) {
  if (t.len && !t.data) return SR_FOREIGN_NO_MEMORY;
  return sr_valid_utf8((const unsigned char *)(t.len ? t.data : ""), t.len)
             ? 0
             : SR_FOREIGN_BAD_TEXT;
}
static int sr_foreign_check_bytes(sr_owned_bytes b) {
  return b.len && !b.data ? SR_FOREIGN_NO_MEMORY : 0;
}
static V sr_foreign_copy_bytes(sr_owned_bytes b) {
  V bytes = sr_text_of(b.len ? (const char *)b.data : "", b.len);
  ((sr_header *)bytes)->tag = SR_BYTES;
  return bytes;
}
static void sr_foreign_defect(int defect) {
  if (defect == SR_FOREIGN_NO_MEMORY) sr_abort("sari: out of memory\n");
  if (defect == SR_FOREIGN_BAD_TEXT)
    sr_abort("sari: a foreign function returned invalid UTF-8\n");
  sr_abort("sari: a foreign function returned an invalid tag\n");
}
|}
      :: Foreign.checks bindings :: List.map build shapes
      @ List.map convert (Foreign.outputs bindings)

let definitions bindings =
  let bindings = Foreign.distinct bindings in
  String.concat ""
    (Foreign.prototypes bindings
     :: Foreign.used_conversions conversions
          (List.map (fun binding -> binding.result) bindings)
    @ composites bindings
    @ List.map
        (fun binding ->
          (if direct binding then "" else helper binding) ^ wrapper binding)
        bindings)
