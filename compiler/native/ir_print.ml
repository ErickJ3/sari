open Ir

let fn out { name; form; params; borrowed; unboxed; returns; body } =
  let names = Hashtbl.create 16 in
  let var v =
    match Hashtbl.find_opt names v with
    | Some n -> n
    | None ->
        let n = Printf.sprintf "v%d" (Hashtbl.length names) in
        Hashtbl.add names v n;
        n
  in
  let atom = function Var v -> var v | Static c -> c in
  let atoms args = String.concat ", " (List.map atom args) in
  let taking = function
    | { fields = []; _ } -> ""
    | { count; fields } ->
        Printf.sprintf " taking %s of %d"
          (String.concat " " (List.map string_of_int fields))
          count
  in
  let path (v, indexes) =
    String.concat "." (var v :: List.map string_of_int indexes)
  in
  let test = function
    | Tag (tag, _) -> Printf.sprintf "#%d" tag
    | Int n -> Int64.to_string n
    | Text s -> Printf.sprintf "%S" s
    | Cons -> "cons"
    | Nil -> "nil"
  in
  let rhs = function
    | Atom a -> atom a
    | Call (f, args) -> Printf.sprintf "call %s(%s)" (atom f) (atoms args)
    | Known (f, Direct, args) -> Printf.sprintf "%s(%s)" f (atoms args)
    | Known (f, Code, args) -> Printf.sprintf "code %s(%s)" f (atoms args)
    | Prim { name; args; borrows; array } ->
        Printf.sprintf "prim %s(%s)%s%s" name (atoms args)
          (if borrows then " borrows" else "")
          (if array then " array" else "")
    | Unboxed { name; args; _ } ->
        Printf.sprintf "unboxed %s(%s)" name (atoms args)
    | Alloc { tag; args; token } ->
        Printf.sprintf "alloc #%d(%s)%s" tag (atoms args)
          (match token with
          | Some { var = t; kept = None } -> " reusing " ^ var t
          | Some { var = t; kept = Some [] } ->
              " reusing " ^ var t ^ " in place"
          | Some { var = t; kept = Some fields } ->
              Printf.sprintf " reusing %s in place keeping %s" (var t)
                (String.concat " " (List.map string_of_int fields))
          | None -> "")
    | Field { path = p; count; borrowed } ->
        Printf.sprintf "field %s of %d%s" (path p) count
          (if borrowed then " borrowed" else "")
    | Captured (v, i) -> Printf.sprintf "captured %s.%d" (var v) i
    | Member (v, i) -> Printf.sprintf "member %s.%d" (var v) i
    | Closure { code; arity; captures } ->
        Printf.sprintf "closure %s/%d [%s]" code arity (atoms captures)
    | Reuse (v, taken) -> "reuse " ^ var v ^ taking taken
  in
  let line depth text =
    Buffer.add_string out (String.make (2 * depth) ' ');
    Buffer.add_string out text;
    Buffer.add_char out '\n'
  in
  let rec expr depth = function
    | Let (x, value, rest) ->
        let x = var x in
        line depth (Printf.sprintf "let %s = %s" x (rhs value));
        expr depth rest
    | If (tests, yes, no) ->
        let condition =
          List.map (fun (p, t) -> path p ^ " is " ^ test t) tests
        in
        line depth ("if " ^ String.concat " && " condition);
        expr (depth + 1) yes;
        line depth "else";
        expr (depth + 1) no
    | Join (x, e, rest) ->
        line depth (Printf.sprintf "join %s =" (var x));
        expr (depth + 1) e;
        expr depth rest
    | Jump a -> line depth ("jump " ^ atom a)
    | Return a -> line depth ("return " ^ atom a)
    | Tail call -> line depth ("tail " ^ rhs call)
    | Loop args -> line depth (Printf.sprintf "loop(%s)" (atoms args))
    | Unreachable -> line depth "unreachable"
    | Dup (v, e) ->
        line depth ("dup " ^ var v);
        expr depth e
    | Drop (v, e) ->
        line depth ("drop " ^ var v);
        expr depth e
    | Drop_taken (v, taken, e) ->
        line depth ("drop " ^ var v ^ taking taken);
        expr depth e
    | Free_token (v, e) ->
        line depth ("free " ^ var v);
        expr depth e
  in
  let scalar = function Double -> "double" | Int64 -> "int64" in
  let param p =
    (if List.mem p borrowed then "borrow " else "")
    ^ (match List.assoc_opt p unboxed with
      | Some s -> scalar s ^ " "
      | None -> "")
    ^ var p
  in
  let params = String.concat ", " (List.map param params) in
  line 0
    (Printf.sprintf "%s %s(%s)%s"
       (match form with Direct -> "fn" | Code -> "code")
       name params
       (match returns with Some s -> " -> " ^ scalar s | None -> ""));
  expr 1 body

let program fns =
  let out = Buffer.create 4096 in
  List.iteri
    (fun i f ->
      if i > 0 then Buffer.add_char out '\n';
      fn out f)
    fns;
  Buffer.contents out
