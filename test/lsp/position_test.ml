let failures = ref 0

let check name text (start, stop) expected =
  let actual =
    Json.to_string (Position.range (Position.source_of text) { start; stop })
  in
  if actual <> expected then (
    incr failures;
    Printf.eprintf "FAIL %s\n  expected: %s\n  actual:   %s\n" name expected
      actual)

let range (line, start) (end_line, stop) =
  Printf.sprintf
    {|{"start":{"line":%d,"character":%d},"end":{"line":%d,"character":%d}}|}
    line start end_line stop

let () =
  let text = "x = 1\nlabel = \"é😀 {nope}\"\n" in
  let start = 6 + String.length "label = \"é😀 {" in
  check "an emoji counts two UTF-16 units before an error" text
    (start, start + 4)
    (range (1, 14) (1, 18));
  check "a range across lines" text (4, start) (range (0, 4) (1, 14));
  if !failures > 0 then exit 1
