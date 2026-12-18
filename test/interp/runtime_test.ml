(* Every module of the standard library is loaded, so every primitive,
   primitive method and capability it declares must have an implementation,
   in the interpreter and in the native backend. *)
let () =
  let imports =
    List.filter_map
      (fun (name, _) -> if name = "Prelude" then None else Some name)
      Std_modules.modules
  in
  let source =
    "use " ^ String.concat ", " imports ^ "\n\nanswer : Int\nanswer = 1\n"
  in
  let modules = (Program.program "all.sari" source).modules in
  let report backend missing =
    List.iter
      (Printf.eprintf "FAIL no %s implementation for %s\n" backend)
      missing
  in
  let interpreted = Eval.missing modules and native = Lower.missing modules in
  report "interpreter" interpreted;
  report "native" native;
  if interpreted <> [] || native <> [] then exit 1

let () =
  let source =
    {|main : Process => List Text -> Int
main _ =
  command = Process.command "sh" ["-c", "echo out; echo err >&2"]
  when Process.run (command with stdout = Process.Discard) is
    Ok f ->
      ok = Bytes.length f.stdout == 0 and Bytes.length f.stderr == 4
      if ok and f.usage.wall.millis >= 0 then 0 else 1
    Err _ -> 2
|}
  in
  let modules = (Program.program "discard.sari" source).modules in
  if Eval.run_main modules [] <> 0 then failwith "Process.Discard"

let () =
  let open Value in
  let call name args = apply (List.assoc name Primitives.primitives) args in
  let check name args expected =
    if not (Primitives.equal (call name args) expected) then (
      Printf.eprintf "FAIL %s\n" name;
      exit 1)
  in
  check "Float.sqrt" [ Float 9. ] (Float 3.);
  check "Float.is_nan" [ call "Float.sqrt" [ Float (-1.) ] ] (bool true);
  check "Float.round" [ Float (-2.5) ] (!just (Int (-3L)));
  check "Float.floor" [ Float (-1.25) ] (!just (Int (-2L)));
  check "Float.ceil" [ Float (-1.25) ] (!just (Int (-1L)));
  List.iter
    (fun name ->
      check name [ Float (-0x1p63) ] (!just (Int Int64.min_int));
      List.iter
        (fun x -> check name [ Float x ] !nothing)
        [ Float.nan; Float.infinity; Float.neg_infinity; 0x1p63 ])
    [ "Float.round"; "Float.floor"; "Float.ceil" ];
  check "Float.fixed" [ Int 2L; Float 0.125 ] (Text "0.12");
  check "Float.fixed" [ Int Int64.min_int; Float (-0.) ] (Text "-0");
  check "Float.fixed"
    [ Int Int64.max_int; Float (-.Float.max_float) ]
    (Text (Printf.sprintf "%.1074f" (-.Float.max_float)))
