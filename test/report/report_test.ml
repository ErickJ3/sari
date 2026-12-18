let failures = ref 0

let check name source (start, stop) expected =
  let actual =
    Report.rich ~path:"f.sari" (Report.index source) { Span.start; stop } "bad"
  in
  if actual <> expected then (
    incr failures;
    Printf.eprintf "FAIL %s\n--- expected\n%s--- actual\n%s" name expected
      actual)

let find source part =
  let rec go index =
    if String.sub source index (String.length part) = part then index
    else go (index + 1)
  in
  let start = go 0 in
  (start, start + String.length part)

let () =
  let source = "a\nb\nc\nd\ne\nf\ng\nh\ni\nj\nk\n  port = try field\n" in
  check "the gutter is as wide as the line number" source
    (find source "try field")
    "f.sari:12:10: bad\n\
    \   |\n\
     12 |   port = try field\n\
    \   |          ^^^^^^^^^\n";

  let source = "x = \"é€😀\" ++ nope\n" in
  check "wide and multi-byte scalars before the span" source
    (find source "nope")
    "f.sari:1:20: bad\n  |\n1 | x = \"é€😀\" ++ nope\n  |               ^^^^\n";

  check "a span over an emoji is two columns wide" source (find source "😀")
    "f.sari:1:11: bad\n  |\n1 | x = \"é€😀\" ++ nope\n  |        ^^\n";

  let caret_under name text column =
    let source = text ^ " ++ nope\n" in
    let start, stop = find source "nope" in
    check name source (start, stop)
      (Printf.sprintf "f.sari:1:%d: bad\n  |\n1 | %s\n  | %s^^^^\n" (start + 1)
         (String.sub source 0 stop) (String.make column ' '))
  in
  caret_under "a combining accent takes no column" "x = \"e\u{0301}\"" 11;
  caret_under "a ZWJ sequence is one wide cluster"
    "x = \"\u{1F469}\u{200D}\u{1F4BB}\"" 12;
  caret_under "a ZWJ family is one wide cluster"
    "x = \"\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\"" 12;
  caret_under "a variation selector takes no column" "x = \"\u{2764}\u{FE0F}\""
    11;
  caret_under "two regional indicators make one wide flag"
    "x = \"\u{1F1E7}\u{1F1F7}\"" 12;
  caret_under "flags pair up in order"
    "x = \"\u{1F1E7}\u{1F1F7}\u{1F1F5}\u{1F1F9}\"" 14;
  caret_under "a skin tone after an emoji takes no column"
    "x = \"\u{1F44D}\u{1F3FD}\"" 12;

  let source = "f =\n\tx\tnope\n" in
  check "tabs expand to the next multiple of four" source (find source "nope")
    "f.sari:2:4: bad\n  |\n2 |     x   nope\n  |         ^^^^\n";

  let source = "f = (1 +\n  2)\n" in
  check "a span across lines stops at the end of its first line" source
    (find source "(1 +\n  2)")
    "f.sari:1:5: bad\n  |\n1 | f = (1 +\n  |     ^^^^ continues to line 2\n";

  check "an empty span gets one caret" "f = \n" (4, 4)
    "f.sari:1:5: bad\n  |\n1 | f = \n  |     ^\n";

  check "a span on the line break points after the text" "f =\r\ng\n" (3, 5)
    "f.sari:1:4: bad\n  |\n1 | f =\n  |    ^\n";

  check "a span past the end points at the end" "f =" (10, 12)
    "f.sari:1:4: bad\n  |\n1 | f =\n  |    ^\n";

  check "an empty source" "" (0, 0) "f.sari:1:1: bad\n  |\n1 | \n  | ^\n";

  let source = "a\n😀 é\n\n" in
  let index = Report.index source in
  for offset = 0 to String.length source do
    let line, column = Span.line_and_column source offset in
    let expected = Printf.sprintf "f.sari:%d:%d: bad\n" line column in
    let actual =
      Report.short ~path:"f.sari" index { start = offset; stop = offset } "bad"
    in
    if actual <> expected then (
      incr failures;
      Printf.eprintf "FAIL short form at %d: %s" offset actual)
  done;

  let main = "use Lib\nx = Lib.shout 1\n" and lib = "shout : Text -> Text\n" in
  let sources = function
    | "main.sari" -> Some (Report.index main)
    | "Lib.sari" -> Some (Report.index lib)
    | _ -> None
  in
  let diagnostic : Diagnostic.t =
    {
      span = { start = find main "1" |> fst; stop = find main "1" |> snd };
      message = "expected Text, found Int";
      related =
        [
          {
            path = "Lib.sari";
            span = { start = 8; stop = 20 };
            message = "the parameter is declared here";
          };
          {
            path = "gone.sari";
            span = { start = 0; stop = 1 };
            message = "lost";
          };
        ];
    }
  in
  let expect name actual expected =
    if actual <> expected then (
      incr failures;
      Printf.eprintf "FAIL %s\n--- expected\n%s--- actual\n%s" name expected
        actual)
  in
  expect "a related location in another file, short"
    (Report.diagnostic ~render:Report.short ~sources ~path:"main.sari"
       diagnostic)
    "main.sari:2:15: expected Text, found Int\n\
     Lib.sari:1:9: note: the parameter is declared here\n\
     gone.sari: note: lost\n";
  expect "a related location in another file, rich"
    (Report.diagnostic ~render:Report.rich ~sources ~path:"main.sari" diagnostic)
    "main.sari:2:15: expected Text, found Int\n\
    \  |\n\
     2 | x = Lib.shout 1\n\
    \  |               ^\n\
     Lib.sari:1:9: note: the parameter is declared here\n\
    \  |\n\
     1 | shout : Text -> Text\n\
    \  |         ^^^^^^^^^^^^\n\
     gone.sari: note: lost\n";

  if !failures > 0 then exit 1
