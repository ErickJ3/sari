(* Borrowed parameters, after Perceus (Reinking, Xie, de Moura and Leijen,
   2021) and Lean's borrow inference (Ullrich and de Moura, 2019). A
   parameter of a top-level function is borrowed when the function never
   consumes it: it only tests it, reads its fields or hands it to borrowed
   positions. A known direct call then keeps its argument and the function
   never drops it. Calls through a closure or a dictionary reach the
   function's [_code], which keeps the owned convention.

   A parameter stays owned when the function could reuse its cell (it reads
   its fields and allocates a cell of the same size), and when a self tail
   call passes it something the function does not borrow itself. An unboxed
   parameter is neither: it is outside reference counting. *)

open Ir
module SMap = Map.Make (String)

let mask masks name = SMap.find_opt name masks

let positions_owned mask atoms =
  match mask with
  | None -> atom_vars atoms
  | Some mask ->
      atom_vars (List.filteri (fun i _ -> not (List.nth mask i)) atoms)

let owned_rhs masks = function
  | Known (name, Direct, args) -> positions_owned (mask masks name) args
  | Prim { borrows = true; _ }
  | Unboxed _ | Field _ | Captured _ | Member _ | Reuse _ ->
      []
  | rhs -> rhs_vars rhs

let rec allocates count = function
  | Let (_, Alloc { args; _ }, _) when List.length args = count -> true
  | Let (_, _, e)
  | Dup (_, e)
  | Drop (_, e)
  | Drop_taken (_, _, e)
  | Free_token (_, e) ->
      allocates count e
  | If (_, a, b) | Join (_, a, b) -> allocates count a || allocates count b
  | Jump _ | Return _ | Tail _ | Loop _ | Unreachable -> false

(* The parameters [f] consumes. A field read from a parameter, directly or
   through other fields, counts as the parameter: consuming the field would
   need a reference to it, and an owned parent may give it a unique one. *)
let consumed masks (f : fn) self =
  let roots = Hashtbl.create 16 in
  let root v = Option.value (Hashtbl.find_opt roots v) ~default:v in
  let lent = function
    | Static _ -> true
    | Var v ->
        let r = root v in
        List.exists2 (fun p borrowed -> borrowed && p = r) f.params self
  in
  let rec go acc = function
    | Let (x, (Field { path = v, indexes; count; _ } as rhs), e) ->
        Hashtbl.replace roots x (root v);
        let reused = indexes <> [] && count > 0 && allocates count f.body in
        go ((if reused then v :: acc else acc) @ owned_rhs masks rhs) e
    | Let (_, rhs, e) -> go (owned_rhs masks rhs @ acc) e
    | If (_, a, b) | Join (_, a, b) -> go (go acc a) b
    | Jump a | Return a -> atom_vars [ a ] @ acc
    | Tail call -> rhs_vars call @ acc
    | Loop args ->
        List.concat
          (List.map2
             (fun (p, borrowed) a ->
               if borrowed && lent a then [] else p :: atom_vars [ a ])
             (List.combine f.params self)
             args)
        @ acc
    | Unreachable -> acc
    | Dup (_, e) | Drop (_, e) | Drop_taken (_, _, e) | Free_token (_, e) ->
        go acc e
  in
  List.map root (go [] f.body)

let step masks (f : fn) =
  match mask masks f.name with
  | None -> masks
  | Some self ->
      let consumed = consumed masks f self in
      let lent p = not (List.mem p consumed || List.mem_assoc p f.unboxed) in
      SMap.add f.name (List.map2 (fun p b -> b && lent p) f.params self) masks

(* Starts from every parameter borrowed and gives up the ones some body
   consumes, until nothing changes. *)
let infer fns =
  let start =
    List.fold_left
      (fun masks (f : fn) ->
        if f.form = Direct && f.name <> "vx_program" then
          SMap.add f.name (List.map (Fun.const true) f.params) masks
        else masks)
      SMap.empty fns
  in
  let rec fix masks =
    let next = List.fold_left step masks fns in
    if SMap.equal ( = ) next masks then masks else fix next
  in
  let masks = fix start in
  List.map
    (fun (f : fn) ->
      match mask masks f.name with
      | None -> f
      | Some self ->
          {
            f with
            borrowed = List.filteri (fun i _ -> List.nth self i) f.params;
          })
    fns
