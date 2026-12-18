let () =
  let source = Position.source_of "a = 1\nb = é + x\n" in
  let other = Position.source_of "x = 2\n" in
  let location (related : Diagnostic.related) =
    Json.Object
      [
        ("uri", String ("file://" ^ related.path));
        ("range", Position.range other related.span);
      ]
  in
  let diagnostic : Diagnostic.t =
    {
      span = { start = 15; stop = 16 };
      message = "type mismatch";
      related =
        [
          {
            path = "/other.voxi";
            span = { start = 0; stop = 1 };
            message = "declared here";
          };
        ];
    }
  in
  let actual = Json.to_string (Features.diagnostic ~location source diagnostic)
  and expected =
    {|{"range":{"start":{"line":1,"character":8},"end":{"line":1,"character":9}},"severity":1,"source":"voxi","message":"type mismatch","relatedInformation":[{"location":{"uri":"file:///other.voxi","range":{"start":{"line":0,"character":0},"end":{"line":0,"character":1}}},"message":"declared here"}]}|}
  in
  if actual <> expected then (
    Printf.eprintf
      "FAIL a related location becomes relatedInformation\n\
      \  expected: %s\n\
      \  actual:   %s\n"
      expected actual;
    exit 1)
