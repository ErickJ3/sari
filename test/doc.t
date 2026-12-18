`sari doc MODULE` prints the exports of a module in declaration order, each
with the doc comment above it. A standard module needs no package.

  $ sari doc Text
  -- The number of bytes of the UTF-8 encoding: byte_length "é" is 2.
  byte_length : Text -> Int
  
  -- The byte at a zero-based byte offset, from 0 to 255, or Nothing outside.
  -- byte_at 1 "é" == Just 169
  byte_at : Int -> Text -> Maybe Int
  
  -- The number of Unicode scalar values: length "a😀" is 2.
  length : Text -> Int
  
  -- A left fold over the scalar values, each given as its code.
  -- fold f z "aé" == f (f z 97) 233
  fold : (a -> Int -> a) -> a -> Text -> a
  
  -- The text of one scalar value, or Nothing for a negative code, a surrogate
  -- or a code past U+10FFFF.
  from_scalar : Int -> Maybe Text
  
  -- The scalars between two zero-based offsets, the end excluded, or Nothing
  -- when out of range. slice 1 2 "a😀b" == Just "😀"
  slice : Int -> Int -> Text -> Maybe Text
  
  -- The bytes between two zero-based offsets, the end excluded, or Nothing
  -- when out of range or inside a scalar. byte_slice 1 5 "a😀b" == Just "😀"
  byte_slice : Int -> Int -> Text -> Maybe Text
  
  -- The lines, split at LF or CRLF; a final line feed starts no empty line.
  -- lines "a\nb\n" == ["a", "b"]
  lines : Text -> List Text
  
  -- The parts before and after the first occurrence of the separator.
  -- split_once "=" "a=b=c" == Just ("a", "b=c")
  split_once : Text -> Text -> Maybe (Text, Text)
  
  -- The text without the ASCII spaces at both ends: space, tab, LF, CR and FF.
  trim : Text -> Text
  
  -- The texts with the separator between them: join ", " ["a", "b"] is "a, b".
  join : Text -> List Text -> Text
  $ sari doc Text.Parse
  -- The integer an optional - and ASCII digits spell, or Nothing for anything
  -- else or a value outside 64 bits. int "-12" == Just -12
  int : Text -> Maybe Int
  
  -- The nearest Float to a JSON number, or Nothing for any other spelling or a
  -- value too large. float "1e-3" == Just 0.001
  float : Text -> Maybe Float

A doc comment is the run of own-line comments right above a signature, type,
capability or class, or above an operation or method inside one. A blank line
ends the run, and a comment above a `use`, an instance or a test, between a
signature and its equations or at the end of a line documents nothing. A
type shows its definition as written, comments inside it included.

  $ mkdir -p shop/Geometry && printf 'package Shop\n' > shop/sari.pkg
  $ cat > shop/Units.sari <<'SARI'
  > scale : Int
  > scale = 2
  > SARI
  $ cat > shop/Geometry/Shapes.sari <<'SARI'
  > -- Above the use lines: not a doc comment.
  > use Units
  > 
  > -- Separated by a blank line: not a doc comment.
  > 
  > -- A shape with integer sides.
  > type Shape
  >   = Circle Int
  >   -- A square.
  >   | Square Int
  > 
  > -- The area, with pi taken as 3.
  > -- area (Square 1) == 2
  > area : Shape -> Int
  > -- Between the signature and its equations: ignored.
  > area (Circle r) = 3 * r * r
  > area (Square side) = side * side * Units.scale
  > 
  > describe : Shape -> Text  -- At the end of a line: ignored.
  > describe _ = "shape"
  > 
  > -- Drawing shapes.
  > capability Canvas
  >   -- Draws one shape.
  >   draw : Shape -> ()
  > 
  >   clear : () -> ()
  > 
  > -- Above a test: ignored.
  > test "a square" = area (Square 2) == 8
  > SARI
  $ sari check shop
  $ (cd shop/Geometry && sari doc Geometry.Shapes)
  -- A shape with integer sides.
  type Shape
    = Circle Int
    -- A square.
    | Square Int
  
  -- The area, with pi taken as 3.
  -- area (Square 1) == 2
  area : Shape -> Int
  
  describe : Shape -> Text
  
  -- Drawing shapes.
  capability Canvas
    -- Draws one shape.
    draw : Shape -> ()
    clear : () -> ()
  $ (cd shop && sari doc Units)
  scale : Int

A comment line indented with a tab is a comment line as the lexer reads it, so
it documents the declaration below it too. Outside any package, the files of
the current directory are modules.

  $ printf '\t-- Indented with a tab.\nx : Int\nx = 1\n' > Tabbed.sari
  $ sari check Tabbed.sari
  $ sari doc Tabbed
  -- Indented with a tab.
  x : Int

A required package's modules are found the way a `use` finds them.

  $ cp -RL ../packages/json json
  $ mkdir probe && printf 'package Probe\nrequire Json path "../json"\n' > probe/sari.pkg
  $ (cd probe && sari doc Json.Read | sed -n '/^-- The member of an Object under the key, read/,/^$/p')
  -- The member of an Object under the key, read with the function; it must
  -- be there. field "id" Read.int value
  field : Text -> (Json.Value -> Result a Error) -> Json.Value -> Result a Error
  

An unknown module, a name that is not a module name and a module of a package
asked for outside it are errors.

  $ sari doc Nope
  sari: unknown module Nope
  [1]
  $ sari doc text
  sari: expected a module name, found 'text'
  [1]
  $ sari doc Units
  sari: unknown module Units
  [1]
