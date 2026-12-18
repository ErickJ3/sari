let failures = ref 0

let fail name details =
  incr failures;
  Printf.eprintf "FAIL %s\n%s\n" name details

let format name source =
  match Formatter.format ~path:"test.voxi" source with
  | Ok output -> Some output
  | Error errors ->
      fail name
        (String.concat "\n"
           (List.map (fun { Diagnostic.message; _ } -> "  " ^ message) errors));
      None

let tree source = Ast.show (fst (Parser.parse ~path:"test.voxi" source))
let sorted_comments source = List.sort compare (Formatter.comments source)

let check_properties name source =
  match format name source with
  | None -> ()
  | Some output ->
      if tree output <> tree source then fail (name ^ ": same tree") output;
      if sorted_comments output <> sorted_comments source then
        fail (name ^ ": comments preserved") output;
      if format name output <> Some output then
        fail (name ^ ": idempotent") output

let check_output name source expected =
  check_properties name source;
  match format name source with
  | Some actual when actual <> expected ->
      fail name
        (Printf.sprintf "  expected:\n%s\n  actual:\n%s" expected actual)
  | _ -> ()

let () =
  check_output "spacing and one-line bodies" "f   x=x+1\n" "f x = x + 1\n";
  check_output "blank lines collapse to one and only where the source had one"
    "a = 1\n\n\n\nb = 2\nb2 = 3\n" "a = 1\n\nb = 2\nb2 = 3\n";
  check_output "equations of one function stay together"
    "sign 0 = 0\nsign n = 1\n" "sign 0 = 0\nsign n = 1\n";
  check_output "imports on one line stay on one line"
    "use Net,Clock\nuse Console\nf = 1\n" "use Net, Clock\nuse Console\nf = 1\n";
  check_output "a pipeline with two stages takes one line per stage"
    "f x = x |> g |> h\n" "f x = x\n  |> g\n  |> h\n";
  check_output "a pipeline with one stage stays on its line" "f x = x |> g\n"
    "f x = x |> g\n";
  check_output "variants with arguments take one line each"
    "type T = A Int | B\n" "type T\n  = A Int\n  | B\n";
  check_output "bare variants stay on one line" "type T = A | B\n"
    "type T = A | B\n";
  check_output "an instance without equations has no block"
    "instance   Ord Int\n\ninstance Show (List  a)\n"
    "instance Ord Int\n\ninstance Show (List a)\n";
  check_output "a long list breaks one item per line"
    "f = g [aaaaaaaaaaaaaaaaaaaa, bbbbbbbbbbbbbbbbbbbbbbbbb, \
     cccccccccccccccccccccc, ddd]\n"
    "f = g [\n\
    \  aaaaaaaaaaaaaaaaaaaa,\n\
    \  bbbbbbbbbbbbbbbbbbbbbbbbb,\n\
    \  cccccccccccccccccccccc,\n\
    \  ddd\n\
     ]\n";
  check_output "a list with a tail keeps its bar"
    "f [x|xs] = [x,x  |xs]\ng [a, b | [c]] = [a | g [b, c]]\n"
    "f [x | xs] = [x, x | xs]\ng [a, b | [c]] = [a | g [b, c]]\n";
  check_output "a long list with a tail breaks before the bar"
    "f = g [aaaaaaaaaaaaaaaaaaaa, bbbbbbbbbbbbbbbbbbbbbbbbb, \
     cccccccccccccccccccccc | ddd]\n"
    "f = g [\n\
    \  aaaaaaaaaaaaaaaaaaaa,\n\
    \  bbbbbbbbbbbbbbbbbbbbbbbbb,\n\
    \  cccccccccccccccccccccc\n\
    \  | ddd\n\
     ]\n";
  check_output "a local equation on a list with a tail"
    "f xs =\n  go [y|_] = y\n  go []=0\n  go xs\n"
    "f xs =\n  go [y | _] = y\n  go [] = 0\n  go xs\n";
  check_output "a long update breaks before each comma"
    "f = record with field_one = value_one, field_two = value_two, field_three \
     = 33333\n"
    "f = record with field_one = value_one\n\
    \  , field_two = value_two\n\
    \  , field_three = 33333\n";
  check_output "a long operator chain breaks before each operator"
    "f = aaaaaaaaaaaaaaaaaaaaaaaaa ++ bbbbbbbbbbbbbbbbbbbbbbbbbbbbbb ++ \
     cccccccccccccccccccccc\n"
    "f = aaaaaaaaaaaaaaaaaaaaaaaaa\n\
    \  ++ bbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\n\
    \  ++ cccccccccccccccccccccc\n";
  check_output "an if that starts its line puts else on its own line"
    "f x =\n  if x then 1 else 2\n" "f x =\n  if x then 1\n  else 2\n";
  check_output "parentheses follow precedence"
    "f = ((a + b)) * (c) - (d - e) == (not (x))\n"
    "f = (a + b) * c - (d - e) == (not x)\n";
  check_output "text keeps its escapes and interpolations"
    "f = (\"a\\{b} {x  +  1} \\\"q\\\"\\t\")\n"
    "f = \"a\\{b} {x  +  1} \\\"q\\\"\\t\"\n";
  check_output "comments stay with their declaration or statement"
    "-- header\n\n\
     f x = -- explain\n\
    \  y = 1 -- one\n\
    \  -- before y\n\
    \  y\n\
    \  -- end of f\n\
     -- before g\n\
     g = [1, -- inside a list\n\
    \  2]\n\
     -- end of file\n"
    "-- header\n\n\
     f x =\n\
    \  -- explain\n\
    \  y = 1  -- one\n\
    \  -- before y\n\
    \  y\n\
    \  -- end of f\n\
     -- before g\n\
     -- inside a list\n\
     g = [1, 2]\n\
     -- end of file\n";
  check_output "a comment between then and else stays inside the if"
    "f x =\n  if x then\n    1\n  else -- why\n    2\n"
    "f x =\n  if x then\n    1\n  else\n    -- why\n    2\n";

  check_output "a primitive type has no definition" "type   List  a\n"
    "type List a\n";
  check_output "comments stay in the then and else blocks they were in"
    "f x =\n\
    \  if c then\n\
    \    -- why a\n\
    \    a\n\
    \    -- end of then\n\
    \  else\n\
    \    -- why b\n\
    \    b\n"
    "f x =\n\
    \  if c then\n\
    \    -- why a\n\
    \    a\n\
    \    -- end of then\n\
    \  else\n\
    \    -- why b\n\
    \    b\n";
  check_output "a comment in the subject of a when goes before the statement"
    "f x =\n  when [x, -- subject\n    y] is\n    A -> 1\n"
    "f x =\n  -- subject\n  when [x, y] is\n    A -> 1\n";
  check_output "a handler in a with list ends its block before the comma"
    "test \"t\" =\n\
    \  with Net where\n\
    \      get _ = Err Net.Timeout\n\
    \  , Clock.fixed 0\n\
    \  1 == 1\n"
    "test \"t\" =\n\
    \  with Net where\n\
    \    get _ = Err Net.Timeout\n\
    \  , Clock.fixed 0\n\
    \  1 == 1\n";
  (let attachments source =
     Comments.attachments source (fst (Parser.parse ~path:"test.voxi" source))
   in
   let source = "f x =\n  if c then\n    -- a\n    a\n  else\n    b\n" in
   let moved = "f x =\n  if c then\n    a\n  else\n    -- a\n    b\n" in
   if attachments moved = attachments source then
     fail "a comment moved to another statement is detected" "");

  (match Formatter.format ~path:"test.voxi" "f = )\n" with
  | Error [ { message = "expected an expression, found ')'"; _ } ] -> ()
  | _ -> fail "a file that does not parse is refused" "");

  let rec voxi_files directory =
    Sys.readdir directory |> Array.to_list
    |> List.concat_map (fun name ->
        let path = Filename.concat directory name in
        if Sys.is_directory path then voxi_files path
        else if Filename.check_suffix name ".voxi" then [ path ]
        else [])
  in
  List.concat_map voxi_files [ "../../examples"; "../../std" ]
  |> List.iter (fun path ->
      let source = In_channel.with_open_bin path In_channel.input_all in
      check_properties path source;
      if format path source <> Some source then
        fail (path ^ " is already formatted") "");

  if !failures > 0 then exit 1
