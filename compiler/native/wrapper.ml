(* The C of the pure foreign bindings of a program. A saturated call runs a
   binding's scalar form on unboxed Int and Float values; a function value
   runs its boxed wrapper, which borrows its arguments like the runtime's
   primitives. *)

open Foreign_binding

let boxed binding = "sr_foreign_" ^ binding.symbol

let scalar = function
  | Int -> Some Ir.Int64
  | Float -> Some Ir.Double
  | Bool | Unit | Text | Bytes | Maybe _ -> None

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

let helper binding =
  let arguments =
    List.concat
      (List.mapi
         (fun i shape ->
           match shape with
           | Int | Float -> [ Printf.sprintf "a%d" i ]
           | Bool -> [ Printf.sprintf "(a%d == SR_TRUE)" i ]
           | Unit -> []
           | Text | Bytes ->
               [
                 Printf.sprintf
                   "(%s){(const void *)sr_txt(a%d)->bytes, \
                    (size_t)sr_txt(a%d)->len}"
                   (Foreign.c_argument shape) i i;
               ]
           | Maybe _ -> [ Foreign.c_argument shape ])
         binding.arguments)
  in
  let call =
    Printf.sprintf "%s(%s)" binding.symbol (String.concat ", " arguments)
  in
  Printf.sprintf "static %s %s(%s) { return %s; }\n"
    (c_type (scalar binding.result))
    (scalar_form binding)
    (parameters (List.map scalar binding.arguments))
    (match binding.result with
    | Int | Float -> call
    | Bool -> "SR_BOOL(" ^ call ^ ")"
    | Unit -> "(" ^ call ^ ", SR_UNIT)"
    | Text -> "sr_foreign_text(" ^ call ^ ")"
    | Bytes -> "sr_foreign_bytes(" ^ call ^ ")"
    | Maybe Int -> "sr_foreign_maybe_int(" ^ call ^ ")"
    | Maybe Text -> "sr_foreign_maybe_text(" ^ call ^ ")"
    | Maybe Bytes -> "sr_foreign_maybe_bytes(" ^ call ^ ")"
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

let definitions bindings =
  let bindings = Foreign.distinct bindings in
  String.concat ""
    (Foreign.prototypes bindings
     :: Foreign.used_conversions conversions
          (List.map (fun binding -> binding.result) bindings)
    @ List.map
        (fun binding ->
          (if direct binding then "" else helper binding) ^ wrapper binding)
        bindings)
