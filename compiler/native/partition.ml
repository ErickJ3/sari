(* Splits a program's final [Ir] into C units that compile apart. Each unit
   holds whole groups of functions:

     - a recursive group: the functions that call or name each other in a
       cycle, mutual tail calls included;
     - a closure with its code; a function's [_code] and [_clo], and a
       constant's getter and cached value, go with the function;
     - a function that loops (a self tail call, or a call into its own
       recursive group) with the short functions it calls, and those they
       call;
     - a function with its only caller, which a C compiler inlines when
       it sees both.

   The last two hold as long as the group fits in a unit: a call across
   units cannot be inlined.

   The groups fill the units in program order, each unit up to its share of
   the emitted size, so that a module's functions tend to stay together. A
   static object goes with the first function that names it. *)

open Ir

type symbol =
  | Function of string
  | Closure_of of string
  | Getter of string
  | Object of string

type part = { fns : fn list; statics : static list; imports : symbol list }

(* The longest callee, in bytes of C, that a loop pulls into its unit, and
   the size a group may reach by pulling callees when a unit's share is
   smaller. A program that small compiles fast anyway, so its loops stay
   whole. *)
let hot_callee = 2048
let hot_group = 32768

(* The symbols that the C of [f] names, through [resolve] for the names
   that atoms and primitives hold. *)
let uses ~settled ~resolve (f : fn) =
  let found = ref [] in
  let add symbol = found := symbol :: !found in
  let name s = Option.iter add (resolve s) in
  let atoms = List.iter (function Static s -> name s | Var _ -> ()) in
  let rhs = function
    | Known (g, _, args) ->
        add (Function g);
        atoms args
    | Closure { code; captures; _ } ->
        add (Function code);
        atoms captures
    | Prim { name = c; args; _ } ->
        name c;
        atoms args
    | Call (f, args) -> atoms (f :: args)
    | Atom a -> atoms [ a ]
    | Unboxed { args; _ } | Alloc { args; _ } -> atoms args
    | Field _ | Captured _ | Member _ | Reuse _ -> ()
  in
  let rec go = function
    | Let (_, r, e) ->
        rhs r;
        go e
    | If (_, a, b) | Join (_, a, b) ->
        go a;
        go b
    | Return a | Jump a -> atoms [ a ]
    | Tail (Known (g, form, args)) when not (settled g) ->
        if form = Direct then add (Closure_of g);
        atoms args
    | Tail r -> rhs r
    | Loop args -> atoms args
    | Unreachable -> ()
    | Dup (_, e) | Drop (_, e) | Drop_taken (_, _, e) | Free_token (_, e) ->
        go e
  in
  go f.body;
  List.rev !found

(* The code of each closure with captures that a body builds. *)
let rec closures acc = function
  | Let (_, Closure { code; _ }, e) -> closures (code :: acc) e
  | Let (_, _, e) | Dup (_, e) | Drop (_, e) | Drop_taken (_, _, e) ->
      closures acc e
  | Free_token (_, e) -> closures acc e
  | If (_, a, b) | Join (_, a, b) -> closures (closures acc a) b
  | Jump _ | Return _ | Tail _ | Loop _ | Unreachable -> acc

let rec loops = function
  | Loop _ -> true
  | Let (_, _, e) | Dup (_, e) | Drop (_, e) | Drop_taken (_, _, e) -> loops e
  | Free_token (_, e) -> loops e
  | If (_, a, b) | Join (_, a, b) -> loops a || loops b
  | Jump _ | Return _ | Tail _ | Unreachable -> false

(* Tarjan's strongly connected components of [edges] over [0, n): the
   component of each vertex, and whether it is a cycle. *)
let components n edges =
  let index = Array.make n (-1) and low = Array.make n 0 in
  let on_stack = Array.make n false and stack = ref [] in
  let component = Array.make n (-1) and cyclic = Array.make n false in
  let next = ref 0 in
  let rec visit v =
    index.(v) <- !next;
    low.(v) <- !next;
    incr next;
    stack := v :: !stack;
    on_stack.(v) <- true;
    List.iter
      (fun w ->
        if index.(w) < 0 then (
          visit w;
          low.(v) <- min low.(v) low.(w))
        else if on_stack.(w) then low.(v) <- min low.(v) index.(w))
      edges.(v);
    if low.(v) = index.(v) then
      let rec pop members =
        match !stack with
        | w :: rest ->
            stack := rest;
            on_stack.(w) <- false;
            component.(w) <- v;
            if w = v then w :: members else pop (w :: members)
        | [] -> members
      in
      let members = pop [] in
      let cycle =
        match members with [ w ] -> List.mem w edges.(w) | _ -> true
      in
      List.iter (fun w -> cyclic.(w) <- cycle) members
  in
  for v = 0 to n - 1 do
    if index.(v) < 0 then visit v
  done;
  (component, cyclic)

let split ~units ~size ~constants statics fns =
  let fns = Array.of_list fns in
  let n = Array.length fns in
  let index = Hashtbl.create n in
  Array.iteri (fun i (f : fn) -> Hashtbl.replace index f.name i) fns;
  let symbols = Hashtbl.create (2 * n) in
  Array.iter
    (fun (f : fn) ->
      Hashtbl.replace symbols f.name (Function f.name);
      if f.form = Direct then
        Hashtbl.replace symbols
          (Lower_state.closure_of f.name)
          (Closure_of f.name))
    fns;
  List.iter (fun c -> Hashtbl.replace symbols ("caf_" ^ c) (Getter c)) constants;
  List.iter
    (fun (s : static) ->
      Hashtbl.replace symbols (Lower_state.address s.name) (Object s.name))
    statics;
  let resolve = Hashtbl.find_opt symbols in
  let static_uses (s : static) = List.filter_map resolve s.names in
  let static_named = Hashtbl.create 64 in
  List.iter (fun (s : static) -> Hashtbl.replace static_named s.name s) statics;
  let settled = Ir.settled (Array.to_list fns) in
  let uses = Array.map (uses ~settled ~resolve) fns in
  let function_of = function
    | Function g | Closure_of g | Getter g -> Hashtbl.find_opt index g
    | Object _ -> None
  in
  let calls =
    Array.map
      (List.filter_map (function
        | (Function _ | Closure_of _) as s -> function_of s
        | Getter _ | Object _ -> None))
      uses
  in
  (* The code of each closure a function builds, static or not. *)
  let closure_codes =
    Array.mapi
      (fun i used ->
        List.filter_map (Hashtbl.find_opt index) (closures [] fns.(i).body)
        @ List.concat_map
            (function
              | Object s ->
                  List.filter_map
                    (function Function _ as g -> function_of g | _ -> None)
                    (static_uses (Hashtbl.find static_named s))
              | _ -> [])
            used)
      uses
  in
  let callers = Array.make n [] in
  Array.iteri
    (fun i called ->
      List.iter
        (fun j -> if j <> i then callers.(j) <- i :: callers.(j))
        (List.sort_uniq compare called))
    calls;
  let sizes = Array.map size fns in
  let total = Array.fold_left ( + ) 0 sizes in
  let hot_limit = max hot_group ((total + units - 1) / max 1 units) in
  let parent = Array.init n Fun.id and weight = Array.copy sizes in
  let rec find i =
    if parent.(i) = i then i
    else
      let root = find parent.(i) in
      parent.(i) <- root;
      root
  in
  let union i j =
    let i = find i and j = find j in
    if i <> j then (
      let root, child = if i < j then (i, j) else (j, i) in
      parent.(child) <- root;
      weight.(root) <- weight.(root) + weight.(child))
  in
  let fits i j = weight.(find i) + weight.(find j) <= hot_limit in
  let component, cyclic = components n calls in
  Array.iteri (fun i c -> union i c) component;
  Array.iteri (fun i codes -> List.iter (union i) codes) closure_codes;
  Array.iteri
    (fun i (f : fn) ->
      if loops f.body || cyclic.(i) then
        let rec pull i =
          List.iter
            (fun j ->
              if find j <> find i && sizes.(j) <= hot_callee && fits i j then (
                union i j;
                pull j))
            calls.(i)
        in
        pull i)
    fns;
  Array.iteri
    (fun j -> function [ i ] when fits i j -> union i j | _ -> ())
    callers;
  let unit_of = Array.make n (-1) in
  let unit_of_root = Hashtbl.create n in
  let filled = ref 0 and unit = ref 0 and units_left = ref (max 1 units) in
  let remaining = ref total and target = ref (total / max 1 units) in
  for i = 0 to n - 1 do
    let root = find i in
    match Hashtbl.find_opt unit_of_root root with
    | Some u -> unit_of.(i) <- u
    | None ->
        if !filled > 0 && !filled >= !target && !units_left > 1 then (
          incr unit;
          decr units_left;
          remaining := !remaining - !filled;
          filled := 0;
          target := !remaining / !units_left);
        Hashtbl.replace unit_of_root root !unit;
        filled := !filled + weight.(root);
        unit_of.(i) <- !unit
  done;
  let count = !unit + 1 in
  let static_unit = Hashtbl.create 64 in
  let rec place unit (s : static) =
    if not (Hashtbl.mem static_unit s.name) then (
      Hashtbl.replace static_unit s.name unit;
      List.iter
        (function
          | Object t -> place unit (Hashtbl.find static_named t) | _ -> ())
        (static_uses s))
  in
  Array.iteri
    (fun i used ->
      List.iter
        (function
          | Object s -> place unit_of.(i) (Hashtbl.find static_named s)
          | _ -> ())
        used)
    uses;
  List.iter (place 0) statics;
  let owner = function
    | Object s -> Hashtbl.find static_unit s
    | symbol -> unit_of.(Option.get (function_of symbol))
  in
  List.init count (fun u ->
      let own_fns =
        List.filteri (fun i _ -> unit_of.(i) = u) (Array.to_list fns)
      in
      let own_statics =
        List.filter
          (fun (s : static) -> Hashtbl.find static_unit s.name = u)
          statics
      in
      let seen = Hashtbl.create 64 in
      let imports =
        List.filter
          (fun symbol ->
            owner symbol <> u
            && (not (Hashtbl.mem seen symbol))
            &&
            (Hashtbl.replace seen symbol ();
             true))
          (List.concat_map static_uses own_statics
          @ List.concat
              (List.filteri (fun i _ -> unit_of.(i) = u) (Array.to_list uses)))
      in
      { fns = own_fns; statics = own_statics; imports })
