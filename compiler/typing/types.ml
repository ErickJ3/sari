(* A type constructor is named by its declaration, [Module.Name]. Application
   is curried, so a type variable can stand for a constructor: [f a] unifies
   with [List Int]. [Rigid] is a type variable of the signature being checked,
   and [Error] marks an expression whose type error is already reported: it
   unifies with everything, so one error does not cause others. *)
type t =
  | Var of variable ref
  | Con of string
  | App of t * t
  | Arrow of t * t
  | Tuple of t list
  | Rigid of string
  | Error

and variable = Unbound of int | Link of t

let counter = ref 0

let fresh () =
  incr counter;
  Var (ref (Unbound !counter))

let unit = Con "()"
let int = Con "Prelude.Int"
let float = Con "Prelude.Float"
let text = Con "Prelude.Text"
let bool = Con "Prelude.Bool"
let list element = App (Con "Prelude.List", element)
let maybe element = App (Con "Prelude.Maybe", element)
let result value error = App (App (Con "Prelude.Result", value), error)
let rec repr = function Var { contents = Link linked } -> repr linked | t -> t

let rec zonk type_ =
  match repr type_ with
  | App (head, argument) -> App (zonk head, zonk argument)
  | Arrow (argument, result) -> Arrow (zonk argument, zonk result)
  | Tuple types -> Tuple (List.map zonk types)
  | other -> other

(* [Con "Prelude.Result"] applied to [a] and [e] is [(Con, [a; e])]. *)
let rec spine type_ =
  match repr type_ with
  | App (head, argument) ->
      let head, arguments = spine head in
      (head, arguments @ [ argument ])
  | other -> (other, [])

let apply head arguments =
  List.fold_left (fun head argument -> App (head, argument)) head arguments

let rec substitute mapping type_ =
  match repr type_ with
  | Rigid name -> (
      match List.assoc_opt name mapping with
      | Some found -> found
      | None -> type_)
  | App (head, argument) ->
      App (substitute mapping head, substitute mapping argument)
  | Arrow (argument, result) ->
      Arrow (substitute mapping argument, substitute mapping result)
  | Tuple types -> Tuple (List.map (substitute mapping) types)
  | other -> other

let rec occurs variable type_ =
  match repr type_ with
  | Var other -> other == variable
  | App (left, right) | Arrow (left, right) ->
      occurs variable left || occurs variable right
  | Tuple types -> List.exists (occurs variable) types
  | Con _ | Rigid _ | Error -> false

exception Mismatch

(* An application whose head is [Error], as in [f Int] once [f] is an error,
   is itself an error. *)
let erroneous type_ = fst (spine type_) = Error

(* A failed unification leaves both types as they were. *)
let unify left right =
  let trail = ref [] in
  let link variable type_ =
    trail := (variable, !variable) :: !trail;
    variable := Link type_
  in
  let rec go left right =
    match (repr left, repr right) with
    | Var left, Var right when left == right -> ()
    | Var variable, other | other, Var variable ->
        if occurs variable other then raise Mismatch;
        link variable other
    | left, right when erroneous left || erroneous right -> ()
    | Con left, Con right when left = right -> ()
    | Rigid left, Rigid right when left = right -> ()
    | App (left_head, left_argument), App (right_head, right_argument) ->
        go left_head right_head;
        go left_argument right_argument
    | Arrow (left_argument, left_result), Arrow (right_argument, right_result)
      ->
        go left_argument right_argument;
        go left_result right_result
    | Tuple lefts, Tuple rights when List.length lefts = List.length rights ->
        List.iter2 go lefts rights
    | _ -> raise Mismatch
  in
  try go left right
  with Mismatch ->
    List.iter (fun (variable, previous) -> variable := previous) !trail;
    raise Mismatch

(* After a reported mismatch, the unknown parts of both types become [Error],
   so the same mistake is not reported again where they are used. *)
let rec poison type_ =
  match repr type_ with
  | Var variable -> variable := Link Error
  | App (left, right) | Arrow (left, right) ->
      poison left;
      poison right
  | Tuple types -> List.iter poison types
  | Con _ | Rigid _ | Error -> ()

let short id =
  match String.rindex_opt id '.' with
  | Some index -> String.sub id (index + 1) (String.length id - index - 1)
  | None -> id

(* Rigid variables of handlers and instances get a [#n] suffix to keep them
   apart from the signature's own; the suffix is not shown. *)
let rigid_name name =
  match String.index_opt name '#' with
  | Some index -> String.sub name 0 index
  | None -> name

(* Names unknown types [a], [b], ... in order of appearance, so the types in
   one message share their names. *)
let printer () =
  let names = ref [] in
  let name_of variable =
    match List.assq_opt variable !names with
    | Some name -> name
    | None ->
        let index = List.length !names in
        let name =
          String.make 1 (Char.chr (Char.code 'a' + (index mod 26)))
          ^ if index >= 26 then string_of_int (index / 26) else ""
        in
        names := (variable, name) :: !names;
        name
  in
  let rec show context type_ =
    let parenthesize needed text = if needed then "(" ^ text ^ ")" else text in
    match repr type_ with
    | Var variable -> name_of variable
    | Con id -> short id
    | Rigid name -> rigid_name name
    | Error -> "?"
    | Tuple types -> "(" ^ String.concat ", " (List.map (show `Top) types) ^ ")"
    | Arrow (argument, result) ->
        parenthesize (context <> `Top)
          (show `Arrow argument ^ " -> " ^ show `Top result)
    | App _ as application ->
        let head, arguments = spine application in
        parenthesize (context = `Argument)
          (String.concat " "
             (show `Argument head :: List.map (show `Argument) arguments))
  in
  show `Top

let show type_ = printer () type_
