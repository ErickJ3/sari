open Ast

type export = { name : string; text : string; members : (string * string) list }

let slice source (span : Span.t) =
  String.sub source span.start (span.stop - span.start)

let newlines source start stop =
  String.fold_left
    (fun count char -> if char = '\n' then count + 1 else count)
    0
    (String.sub source start (stop - start))

(* The comments right above [start] that the lexer read on lines of their own,
   with no blank line between them or before [start], whatever blanks indent
   them:

     f x = 1  -- c  <- ends the run: a token precedes it on its line
     -- a           <- doc of g
     -- b           <- doc of g
     g : Int        <- start *)
let doc_above source ~token_stops ~comments start =
  let previous =
    List.fold_left
      (fun found stop -> if stop <= start then Some stop else found)
      None token_stops
  in
  let after_previous (comment : Span.t) =
    comment.start < start
    && match previous with Some stop -> stop <= comment.start | None -> true
  in
  let own_line (comment : Span.t) =
    match previous with
    | Some stop -> newlines source stop comment.start > 0
    | None -> true
  in
  let rec run next lines = function
    | (comment : Span.t) :: earlier
      when newlines source comment.stop next = 1 && own_line comment ->
        run comment.start (String.trim (slice source comment) :: lines) earlier
    | _ -> lines
  in
  run start [] (List.rev (List.filter after_previous comments))

let exports (module_ : Interface.module_) =
  let { Lexer.tokens; comments; _ } = Lexer.tokenize ~path:"" module_.source in
  let token_stops =
    List.filter_map
      (fun (_, (span : Span.t)) ->
        if span.stop > span.start then Some span.stop else None)
      tokens
  in
  let documented ?(indent = "") start text =
    List.map
      (fun line -> indent ^ line)
      (doc_above module_.source ~token_stops ~comments start)
    @ [ indent ^ text ]
    |> String.concat "\n"
  in
  let member ({ value; span } : signature) =
    (value.subject.value, span, slice module_.source span)
  in
  let with_members (declaration : declaration) (name : name) head_stop members =
    let members = List.map member members in
    let head =
      slice module_.source { declaration.span with stop = head_stop }
    in
    {
      name = name.value;
      text =
        documented declaration.span.start
          (String.concat "\n"
             (head
             :: List.map
                  (fun (_, (span : Span.t), text) ->
                    documented ~indent:"  " span.start text)
                  members));
      members =
        List.map
          (fun (name, (span : Span.t), text) ->
            (name, documented span.start text))
          members;
    }
  in
  List.filter_map
    (fun (declaration : declaration) ->
      match declaration.value with
      | Signature { value = { subject = name; _ }; _ } | Type { name; _ } ->
          Some
            {
              name = name.value;
              text =
                documented declaration.span.start
                  (slice module_.source declaration.span);
              members = [];
            }
      | Capability { name; operations } ->
          Some (with_members declaration name name.span.stop operations)
      | Class { name; parameter; methods } ->
          Some
            (with_members declaration name parameter.span.stop
               (List.map fst methods))
      | Instance _ | Equation _ | Test _ -> None)
    module_.file.declarations

let describe module_ name =
  List.find_map
    (fun export ->
      if export.name = name then Some export.text
      else List.assoc_opt name export.members)
    (exports module_)

let show module_ =
  String.concat "\n\n" (List.map (fun export -> export.text) (exports module_))

let load ~packages ~root name =
  let path = Filename.concat root "_doc.sari" in
  let _, modules =
    Loader.load ~std:Std_modules.modules ~packages
      ~buffer:(fun _ -> None)
      ~root
      [ Loader.File (path, "use " ^ name ^ "\n") ]
  in
  match modules with
  | { imports = [ (_, Some found) ]; _ } :: _ -> Ok found
  | { errors = { contents = error :: _ }; _ } :: _ -> Error error.message
  | _ -> Error ("unknown module " ^ name)
