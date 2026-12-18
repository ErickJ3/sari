(* Coverage of a matrix of patterns. A row is the patterns of one case, left
   to right. Both questions, whether a row can match a value the rows above
   miss and which values no row matches, split the first column by
   constructor and recurse on the arguments plus the remaining columns.

   A list is empty or a head and a tail, so [a, b] is

     Constructor (cons, [a; Constructor (cons, [b; Constructor (nil, [])])])

   both with shape [List]: arity 0 for empty, 2 for a head and a tail. *)

type literal = Int of int64 | Text of string
type shape = Variant of string | Tuple | List | Literal of literal

(* [siblings] lists every constructor of the type, or is [None] when there are
   infinitely many: literals. *)
type constructor = {
  shape : shape;
  arity : int;
  siblings : (shape * int) list option;
}

type t = Any | Constructor of constructor * t list

let literal value =
  Constructor ({ shape = Literal value; arity = 0; siblings = None }, [])

let same left right = left.shape = right.shape && left.arity = right.arity
let wildcards count = List.init count (fun _ -> Any)
let list_siblings = Some [ (List, 0); (List, 2) ]
let nil = Constructor ({ shape = List; arity = 0; siblings = list_siblings }, [])

let cons head tail =
  Constructor
    ({ shape = List; arity = 2; siblings = list_siblings }, [ head; tail ])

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

(* Rows of patterns that no row of [rows] matches, [width] patterns each. *)
let rec missing rows width =
  if width = 0 then if rows = [] then [ [] ] else []
  else
    let heads = heads rows in
    match complete heads with
    | Some all ->
        let missing_with constructor =
          List.map
            (fun row ->
              let arguments, rest = split constructor.arity row in
              Constructor (constructor, arguments) :: rest)
            (missing
               (specialize constructor rows)
               (constructor.arity + width - 1))
        in
        if (List.hd all).shape = List then shortest_missing missing_with all
        else List.concat_map missing_with all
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
            | _ -> List.map (fun row -> unused heads :: row) rows))

(* A value no head matches, so the example is one no case matches. *)
and unused heads =
  let used literal =
    List.exists (fun head -> head.shape = Literal literal) heads
  in
  let rec first candidate n =
    if used (candidate n) then first candidate (n + 1) else candidate n
  in
  match heads with
  | { shape = Literal (Int _); _ } :: _ ->
      literal (first (fun n -> Int (Int64.of_int n)) 0)
  | { shape = Literal (Text _); _ } :: _ ->
      literal (first (fun n -> Text (String.make n 'a')) 0)
  | _ -> Any

(* Empty comes before a head and a tail, so the first list that misses
   anything is the shortest. *)
and shortest_missing missing_with = function
  | [] -> []
  | constructor :: rest -> (
      match missing_with constructor with
      | [] -> shortest_missing missing_with rest
      | rows -> rows)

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
  | Constructor ({ shape = List; _ }, _) as list ->
      "[" ^ String.concat ", " (List.map show (elements list)) ^ "]"
  | Constructor ({ shape = Literal (Int value); _ }, _) -> Int64.to_string value
  | Constructor ({ shape = Literal (Text text); _ }, _) -> Ast.quote text

(* A missing tail of [_] stands for every tail, the empty one included. *)
and elements = function
  | Constructor ({ shape = List; _ }, [ head; tail ]) -> head :: elements tail
  | _ -> []

let show_row = function
  | [ pattern ] -> show pattern
  | row -> String.concat " " (List.map (show ~nested:true) row)
