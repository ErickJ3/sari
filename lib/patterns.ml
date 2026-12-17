(* Coverage of a matrix of patterns. A row is the patterns of one case, left
   to right. Both questions, whether a row can match a value the rows above
   miss and which values no row matches, split the first column by
   constructor and recurse on the arguments plus the remaining columns. *)

type shape = Variant of string | Tuple | List | Literal of string

(* [siblings] lists every constructor of the type, or is [None] when there are
   infinitely many: literals and list lengths. *)
type constructor = {
  shape : shape;
  arity : int;
  siblings : (shape * int) list option;
}

type t = Any | Constructor of constructor * t list

let same left right = left.shape = right.shape && left.arity = right.arity
let wildcards count = List.init count (fun _ -> Any)

let specialize constructor rows =
  List.filter_map
    (function
      | Any :: rest -> Some (wildcards constructor.arity @ rest)
      | Constructor (other, arguments) :: rest when same constructor other ->
          Some (arguments @ rest)
      | _ -> None)
    rows

let default rows =
  List.filter_map (function Any :: rest -> Some rest | _ -> None) rows

let heads rows =
  List.fold_left
    (fun heads row ->
      match row with
      | Constructor (constructor, _) :: _
        when not (List.exists (same constructor) heads) ->
          heads @ [ constructor ]
      | _ -> heads)
    [] rows

let siblings_of constructor =
  Option.map
    (List.map (fun (shape, arity) ->
         { shape; arity; siblings = constructor.siblings }))
    constructor.siblings

let absent heads =
  match heads with
  | [] -> None
  | first :: _ ->
      Option.map
        (List.filter (fun sibling -> not (List.exists (same sibling) heads)))
        (siblings_of first)

let complete heads =
  match absent heads with Some [] -> siblings_of (List.hd heads) | _ -> None

let rec useful rows row =
  match row with
  | [] -> rows = []
  | Constructor (constructor, arguments) :: rest ->
      useful (specialize constructor rows) (arguments @ rest)
  | Any :: rest -> (
      match complete (heads rows) with
      | Some all ->
          List.exists
            (fun constructor ->
              useful
                (specialize constructor rows)
                (wildcards constructor.arity @ rest))
            all
      | None -> useful (default rows) rest)

let rec split count list =
  if count = 0 then ([], list)
  else
    match list with
    | first :: rest ->
        let taken, left = split (count - 1) rest in
        (first :: taken, left)
    | [] -> ([], [])

(* The list patterns of a column match some lengths; the shortest length
   they miss makes a clearer example than [_]. *)
let shortest_list_missing heads =
  match heads with
  | { shape = List; _ } :: _ ->
      let rec from length =
        if List.exists (fun head -> head.arity = length) heads then
          from (length + 1)
        else length
      in
      let arity = from 0 in
      Some { shape = List; arity; siblings = None }
  | _ -> None

(* Rows of patterns that no row of [rows] matches, [width] patterns each. *)
let rec missing rows width =
  if width = 0 then if rows = [] then [ [] ] else []
  else
    let heads = heads rows in
    match complete heads with
    | Some all ->
        List.concat_map
          (fun constructor ->
            List.map
              (fun row ->
                let arguments, rest = split constructor.arity row in
                Constructor (constructor, arguments) :: rest)
              (missing
                 (specialize constructor rows)
                 (constructor.arity + width - 1)))
          all
    | None -> (
        match missing (default rows) (width - 1) with
        | [] -> []
        | rows -> (
            match absent heads with
            | Some (_ :: _ as absent) ->
                List.concat_map
                  (fun constructor ->
                    List.map
                      (fun row ->
                        Constructor (constructor, wildcards constructor.arity)
                        :: row)
                      rows)
                  absent
            | _ -> (
                match shortest_list_missing heads with
                | Some constructor ->
                    List.map
                      (fun row ->
                        Constructor (constructor, wildcards constructor.arity)
                        :: row)
                      rows
                | None -> List.map (fun row -> Any :: row) rows)))

let rec show ?(nested = false) = function
  | Any -> "_"
  | Constructor ({ shape = Variant name; _ }, []) -> name
  | Constructor ({ shape = Variant name; _ }, arguments) ->
      let text =
        String.concat " " (name :: List.map (show ~nested:true) arguments)
      in
      if nested then "(" ^ text ^ ")" else text
  | Constructor ({ shape = Tuple; _ }, arguments) ->
      "(" ^ String.concat ", " (List.map show arguments) ^ ")"
  | Constructor ({ shape = List; _ }, arguments) ->
      "[" ^ String.concat ", " (List.map show arguments) ^ "]"
  | Constructor ({ shape = Literal literal; _ }, _) -> literal

let show_row = function
  | [ pattern ] -> show pattern
  | row -> String.concat " " (List.map (show ~nested:true) row)
