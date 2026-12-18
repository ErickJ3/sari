open Ir
open Lower_state

(* The tests and bindings of a pattern at [path]. [count] is the number of
   fields of the cell at the root of the path. *)
let rec pattern p path count (pat : Typed.pattern) (tests, binds) =
  let sub index = (fst path, snd path @ index) in
  match pat with
  | Wildcard | Unit -> (tests, binds)
  | Bind name -> (tests, binds @ [ (name, path, count) ])
  | Int n -> (tests @ [ (path, Int n) ], binds)
  | Text s -> (tests @ [ (path, Text s) ], binds)
  | Constructor { name; arguments; _ } ->
      patterns p sub arguments count (tests @ [ (path, tag_test p name) ], binds)
  | Tuple items -> patterns p sub items count (tests, binds)
  | List (items, tail) ->
      let rec cells depth items acc =
        let tails = List.init depth (fun _ -> 1) in
        match (items, tail) with
        | [], None -> (fst acc @ [ (sub tails, Nil) ], snd acc)
        | [], Some tail -> pattern p (sub tails) count tail acc
        | item :: rest, _ ->
            let tests, binds = acc in
            let acc =
              pattern p
                (sub (tails @ [ 0 ]))
                count item
                (tests @ [ (sub tails, Cons) ], binds)
            in
            cells (depth + 1) rest acc
      in
      cells 0 items (tests, binds)

and patterns p sub items count acc =
  snd
    (List.fold_left
       (fun (index, acc) item ->
         (index + 1, pattern p (sub [ index ]) count item acc))
       (0, acc) items)

let root_count (pat : Typed.pattern) =
  match pat with
  | Constructor { arguments; _ } -> List.length arguments
  | Tuple items -> List.length items
  | List (_ :: _, _) -> 2
  | _ -> 0

let match_patterns p subjects pats =
  List.fold_left2
    (fun acc subject pat -> pattern p (subject, []) (root_count pat) pat acc)
    ([], []) subjects pats

let rec bind_fields p env binds k =
  match binds with
  | [] -> k env
  | (name, (v, []), _) :: rest ->
      bind_fields p (SMap.add name { atom = Var v; known = None } env) rest k
  | (name, path, count) :: rest ->
      bind p
        (Field { path; count; borrowed = false })
        (fun atom ->
          bind_fields p (SMap.add name { atom; known = None } env) rest k)
