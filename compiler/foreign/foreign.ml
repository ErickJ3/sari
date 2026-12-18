open Foreign_binding

type binding = { group : string; arity : int; binding : t }

let schema ~grants modules =
  let symbols = Hashtbl.create 16 in
  let normalize binding =
    let group =
      match binding.trust with
      | Trusted_pure -> "Math"
      | Operation capability -> (
          match List.assoc_opt (capability, binding.symbol) grants with
          | Some group -> group
          | None ->
              failwith (binding.symbol ^ " is not approved for " ^ capability))
    in
    let prototype = (binding.arguments, binding.result) in
    (match Hashtbl.find_opt symbols binding.symbol with
    | Some other when other <> prototype ->
        failwith ("incompatible bindings for " ^ binding.symbol)
    | _ -> Hashtbl.replace symbols binding.symbol prototype);
    { group; arity = List.length binding.arguments; binding }
  in
  List.concat_map (fun (m : Typed.module_) -> m.foreign) modules
  |> List.sort (fun a b -> String.compare a.id b.id)
  |> List.map normalize

let shape = function
  | Int -> "Int"
  | Float -> "Float"
  | Bool -> "Bool"
  | Unit -> "()"
  | Text -> "Text"
  | Bytes -> "Bytes"

let write channel { group; arity; binding } =
  let trust =
    match binding.trust with
    | Trusted_pure -> "trusted_pure"
    | Operation _ -> "capability"
  in
  Printf.fprintf channel "%s %s %s/%d : %s = %S\n" group trust binding.id arity
    (String.concat " -> "
       (List.map shape (binding.arguments @ [ binding.result ])))
    binding.symbol

let generate ~grants providers =
  let checked = Program.providers providers in
  let sources path =
    List.find_map
      (fun (file, source, _) ->
        if file = path then Some (Report.index source) else None)
      checked.files
  in
  let errors =
    List.concat_map
      (fun (path, _, errors) ->
        List.map (Report.diagnostic ~render:Report.short ~sources ~path) errors)
      checked.files
  in
  if errors <> [] then (
    List.iter prerr_string errors;
    exit 1);
  match schema ~grants checked.modules with
  | bindings -> List.iter (write stdout) bindings
  | exception Failure message ->
      prerr_endline message;
      exit 1
