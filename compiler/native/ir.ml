(* First-order code for the native backend, between the typed tree and C.
   Every intermediate value has a variable, closures are explicit, and the
   tail of each function says how it leaves: return, tail call or loop.
   [Perceus] adds the reference counting, [Emit] prints C. *)

type var = int

(* A [Static] is a C expression for a value outside reference counting: an
   immediate or a static object. *)
type atom = Var of var | Static of string

(* Where a pattern looks: field indexes from a variable, a list cell being
   (head, tail). *)
type path = var * int list

(* How a constructor's values look among the other values of its type: an
   immediate, the only cell of the type, or one of its several cells. *)
type shape = Immediate | Sole_cell | Cell
type test = Tag of int * shape | Int of Int64.t | Text of string | Cons | Nil
type form = Direct | Code
type scalar = Double | Int64

(* The fields [fields] of a cell of [count] fields, read without a reference
   of their own: when the cell goes away, a unique cell gives them its
   references and a shared one dups them. *)
type taken = { count : int; fields : int list }

(* The reuse token an allocation fills, 0 at run time when the cell was
   shared. [kept] is [Some fields] when the cell is known to be of the
   constructor allocated: a unique cell then keeps its header and [fields],
   which already hold the values allocated. *)
type token = { var : var; kept : int list option }

type rhs =
  | Atom of atom
  (* A call of a closure. *)
  | Call of atom * atom list
  (* A call of a generated function: [Direct] takes its parameters,
     [Code] is a closure's code and takes the closure first. *)
  | Known of string * form * atom list
  (* A runtime function. [borrows]: it leaves its arguments to the caller,
     who still owns them; [array]: it takes them as a count and an array. *)
  | Prim of { name : string; args : atom list; borrows : bool; array : bool }
  (* A Float as a C double or an Int as a C int64_t, outside reference
     counting: a runtime function on such values, or [sr_double] or [sr_int]
     reading a boxed value it borrows. An unboxed argument is the variable
     of another [Unboxed] or a C literal. *)
  | Unboxed of { name : string; args : atom list; scalar : scalar }
  | Alloc of { tag : int; args : atom list; token : token option }
  (* A field, read from a variable the caller keeps; [count] is how many
     fields the variable's cell has. A [borrowed] field takes no reference
     of its own: its parent is borrowed and outlives it, or its parent
     gives it one when it goes away ([taken]). *)
  | Field of { path : path; count : int; borrowed : bool }
  | Captured of var * int
  | Member of var * int
  | Closure of { code : string; arity : int; captures : atom list }
  (* The cell of a variable the code gives up, kept for reuse when unique. *)
  | Reuse of var * taken

type expr =
  | Let of var * rhs * expr
  | If of (path * test) list * expr * expr
  (* [Join (x, e, rest)]: run [e], whose [Jump a] leaves bind [x], then
     [rest]. *)
  | Join of var * expr * expr
  | Jump of atom
  | Return of atom
  (* A [Call] or a [Known] in tail position. *)
  | Tail of rhs
  (* A tail call of the function itself: new parameters, then its start. *)
  | Loop of atom list
  | Unreachable
  | Dup of var * expr
  | Drop of var * expr
  | Drop_taken of var * taken * expr
  | Free_token of var * expr

(* An object of the program outside reference counting, defined in C as
   [c_type name = value]. [code] is the function a static closure runs,
   defined before it; [names] are the atoms and function names its value
   holds. *)
type static = {
  name : string;
  c_type : string;
  value : string;
  code : string;
  names : string list;
}

(* [borrowed]: the parameters a known direct call lends to the function,
   which neither consumes nor drops them. [unboxed]: the parameters a known
   direct call passes as C scalars, outside reference counting; [returns]:
   the scalar the function returns, if it returns one. Its [_code] takes and
   returns boxed values. *)
type fn = {
  name : string;
  form : form;
  params : var list;
  borrowed : var list;
  unboxed : (var * scalar) list;
  returns : scalar option;
  body : expr;
}

module Vars = Set.Make (Int)

let borrows (f : fn) = List.map (fun p -> List.mem p f.borrowed) f.params

let atom_vars atoms =
  List.filter_map (function Var v -> Some v | Static _ -> None) atoms

let rhs_vars = function
  | Atom a -> atom_vars [ a ]
  | Call (f, args) -> atom_vars (f :: args)
  | Known (_, _, args) | Prim { args; _ } | Unboxed { args; _ } ->
      atom_vars args
  | Alloc { args; token; _ } ->
      atom_vars args @ Option.to_list (Option.map (fun t -> t.var) token)
  | Field { path = v, _; _ } | Captured (v, _) | Member (v, _) | Reuse (v, _) ->
      [ v ]
  | Closure { captures; _ } -> atom_vars captures

let test_vars tests = List.map (fun ((v, _), _) -> v) tests

let rec free = function
  | Let (x, rhs, body) ->
      Vars.union (Vars.of_list (rhs_vars rhs)) (Vars.remove x (free body))
  | If (tests, yes, no) ->
      Vars.union
        (Vars.of_list (test_vars tests))
        (Vars.union (free yes) (free no))
  | Join (x, e, rest) -> Vars.union (free e) (Vars.remove x (free rest))
  | Jump a | Return a -> Vars.of_list (atom_vars [ a ])
  | Tail call -> Vars.of_list (rhs_vars call)
  | Loop args -> Vars.of_list (atom_vars args)
  | Unreachable -> Vars.empty
  | Dup (v, e) | Drop (v, e) | Drop_taken (v, _, e) | Free_token (v, e) ->
      Vars.add v (free e)

(* The variables a body binds to C scalars: the results of [Unboxed] and of
   known calls of the functions that [returns] says return one. *)
let scalars returns body =
  let rec go acc = function
    | Let (x, rhs, e) ->
        let acc =
          match rhs with
          | Unboxed { scalar; _ } -> (x, scalar) :: acc
          | Known (name, _, _) -> (
              match returns name with Some s -> (x, s) :: acc | None -> acc)
          | _ -> acc
        in
        go acc e
    | Dup (_, e) | Drop (_, e) | Drop_taken (_, _, e) | Free_token (_, e) ->
        go acc e
    | If (_, a, b) | Join (_, a, b) -> go (go acc a) b
    | Jump _ | Return _ | Tail _ | Loop _ | Unreachable -> acc
  in
  go [] body

(* The functions a body tail-calls by name, [None] for a call of a closure. *)
let rec tail_calls acc = function
  | Let (_, _, e)
  | Dup (_, e)
  | Drop (_, e)
  | Drop_taken (_, _, e)
  | Free_token (_, e) ->
      tail_calls acc e
  | If (_, e, other) | Join (_, e, other) -> tail_calls (tail_calls acc e) other
  | Tail (Known (name, _, _)) -> Some name :: acc
  | Tail _ -> None :: acc
  | Jump _ | Return _ | Loop _ | Unreachable -> acc

(* The functions that never return SR_TAILCALL: each of their tail calls
   goes to such a function, which they call directly. The least fixpoint, so
   that mutual tail recursion stays on the trampoline, in constant stack. *)
let settled fns =
  let settled = Hashtbl.create 256 in
  let is_settled = function
    | Some name -> Hashtbl.mem settled name
    | None -> false
  in
  let rec grow unsettled =
    let now, later =
      List.partition (fun (_, tails) -> List.for_all is_settled tails) unsettled
    in
    List.iter (fun (name, _) -> Hashtbl.replace settled name ()) now;
    if now <> [] then grow later
  in
  grow (List.map (fun (f : fn) -> (f.name, tail_calls [] f.body)) fns);
  Hashtbl.mem settled

(* Which function returns which scalar, by name. *)
let returns fns =
  let table = Hashtbl.create 64 in
  List.iter
    (fun (f : fn) -> Option.iter (Hashtbl.replace table f.name) f.returns)
    fns;
  Hashtbl.find_opt table
