The repository's Json package checks, passes its tests and is in the
canonical layout, with this build's sari. Dune links the package into the
sandbox and sari refuses a linked manifest, so the test works on a copy.

  $ cp -RL ../packages/json json
  $ sari check json
  $ sari test json
  ok an integer spelling gives its Int
  ok a fraction, an exponent or a value outside 64 bits gives Nothing
  ok a value that is not a number gives Nothing
  ok a number spelling gives the nearest Float
  ok -0 gives negative zero
  ok a large integer spelling gives the nearest Float
  ok a spelling too large for a Float gives Nothing
  ok a value that is not a number has no Float
  ok every two-character escape
  ok \u escapes take either case of hex digit, U+0000 included
  ok a surrogate pair is one scalar
  ok a lone high surrogate is unpaired at its backslash
  ok a lone low surrogate is unpaired
  ok a reversed pair is unpaired at the low half
  ok a high surrogate before a non-surrogate escape is unpaired
  ok a high surrogate before a broken escape reports the broken one
  ok a broken escape is rejected at its backslash
  ok the offset of a broken escape counts bytes, not scalars
  ok short, non-hex and upper-case u escapes are invalid
  ok UTF-8 outside escapes is kept as it is
  ok a raw control character or NUL in a string is rejected
  ok an unterminated string ends at the end of the input
  ok numbers keep their spelling
  ok a number with a leading zero is rejected
  ok a number needs digits after -, the dot and the exponent
  ok +, a leading dot, hex, NaN and Infinity are not numbers
  ok true, false and null
  ok a misspelled literal is invalid
  ok any value may stand alone, with spaces around it
  ok arrays and their separators
  ok object members keep their order
  ok duplicate keys are all kept, in order
  ok malformed objects
  ok trailing input is rejected where it starts
  ok empty or blank input has no value
  ok only space, tab, LF and CR are whitespace, so a BOM is rejected
  ok 512 nested arrays parse
  ok the 513th nested array is rejected where it opens
  ok objects count toward the same depth
  ok encoding a parsed fixture gives its canonical form
  ok a parsed fixture with non-ASCII text and a large integer round-trips
  ok the canonical form is a fixed point
  ok strings escape quote, backslash and control characters, and nothing else
  ok empty texts, arrays and objects and every literal
  ok members are written in their stored order, duplicates included
  ok a record reads field by field
  ok a wrong type deep inside reports its path
  ok a missing field is reported at its own path
  ok nested arrays read by index
  ok an index outside the array, negative included, is missing
  ok reading a field or an index of the wrong kind names the kind found
  ok a number that is not an Int shows its spelling
  ok an optional field may be absent or null
  ok a key that is not a plain name is quoted in the path
  ok the first of duplicate keys is read
  55 passed, 0 failed
  $ sari fmt --check json

Both backends parse the same inputs the same way: 512 nested arrays and
objects, one level more, a broken escape after non-ASCII text (its offset
counts bytes), a large integer and a fraction kept as spelled, and an object
with a duplicate key, its members in source order, and a string with control
characters and escapes, each value written back by the encoder. The native build checks its memory too.

  $ mkdir probe && printf 'package Probe\nrequire Json path "../json"\n' > probe/sari.pkg
  $ cat > probe/main.sari <<'SARI'
  > use Json
  > use Json.Parse
  > 
  > repeat : Int -> Text -> Text
  > repeat n piece = if n <= 0 then "" else piece ++ repeat (n - 1) piece
  > 
  > depth : Json.Value -> Int
  > depth (Json.Array [item]) = 1 + depth item
  > depth (Json.Object [(_, item)]) = 1 + depth item
  > depth (Json.Array _) = 1
  > depth (Json.Object _) = 1
  > depth _ = 0
  > 
  > report : Text -> Text
  > report text =
  >   when Json.Parse.parse text is
  >     Ok value -> if depth value > 2 then "ok depth {show (depth value)}" else "ok {Json.encode value}"
  >     Err problem -> "error at {show problem.offset}: {problem.reason}"
  > 
  > main : Console => List Text -> ()
  > main _ =
  >   arrays n = repeat n "[" ++ repeat n "]"
  >   objects n = repeat (n - 1) "\{\"a\":" ++ "\{}" ++ repeat (n - 1) "}"
  >   inputs = [arrays 512, objects 512, arrays 513, objects 513, "[\"é😀\\q\"]", "[12345678901234567890, 1.50]", "\{\"b\":1,\"a\":[true,null],\"b\":\"é\"}", "\"\\u0001\\n\\t\\\"\\\\\\/€\""]
  >   List.each (\input -> Console.print (report input)) inputs
  > SARI
  $ sari run probe/main.sari > run.out && cat run.out
  ok depth 512
  ok depth 512
  error at 512: nesting deeper than 512
  error at 2560: nesting deeper than 512
  error at 8: invalid escape
  ok [12345678901234567890,1.50]
  ok {"b":1,"a":[true,null],"b":"é"}
  ok "\u0001\n\t\"\\/€"
  $ sari build --debug probe/main.sari -o probe/main && ./probe/main > build.out
  $ diff run.out build.out

A long string with escapes and non-ASCII text inside 512 nested arrays
encodes to its own encoding plus one bracket on each side per level, and
parses back to the same value, in both backends. `bench/jsonencode` times
the same nesting against the flat string.

  $ cat > probe/deep.sari <<'SARI'
  > use Json
  > use Json.Parse
  > 
  > wrap : Int -> Json.Value -> Json.Value
  > wrap depth value = if depth == 0 then value else wrap (depth - 1) (Json.Array [value])
  > 
  > copies : Int -> Text -> Text
  > copies n piece =
  >   go done left = if left == 0 then done else go [piece | done] (left - 1)
  >   Text.join "" (go [] n)
  > 
  > main : Console => List Text -> ()
  > main _ =
  >   flat = Json.String (copies 10000 "é\"x\n😀")
  >   deep = wrap 512 flat
  >   encoded = Json.encode deep
  >   Console.print "{Text.byte_length (Json.encode flat)} {Text.byte_length encoded}"
  >   Console.print (if Json.Parse.parse encoded == Ok deep then "round trip" else "changed")
  > SARI
  $ sari run probe/deep.sari
  110002 111026
  round trip
  $ sari build --debug probe/deep.sari -o probe/deep && ./probe/deep
  110002 111026
  round trip
