# Json

A JSON parser written in Voxi, following RFC 8259. A program requires it as a path package:

```text
package Shop
require Json path "../voxi/packages/json"
```

## Modules

- `Json` holds the value type and its accessors.
- `Json.Parse` holds the parser.
- `Tests.voxi` holds the tests. It is private to the package.

## Values

```voxi
type Value
  = Null
  | Boolean Bool
  | Number Text
  | String Text
  | Array (List Value)
  | Object (List (Text, Value))
```

A number keeps its source spelling, so `1.50` and `12345678901234567890` come back exactly as they were written. `Json.to_int` gives the `Int` of a number spelled as an integer (no fraction, no exponent) that fits in 64 bits, and `Nothing` for anything else. `Json.to_float` gives the `Float` nearest to a number (`-0` gives `-0.0`), and `Nothing` for a number too large for a double or a value that is not a number.

An object is the list of its members in source order. The parser keeps every member, duplicate keys included, so `{"a":1,"a":2}` has two members. RFC 8259 leaves the meaning of a duplicate open; a lookup by key takes the first member with that key.

## Parsing

`Json.Parse.parse : Text -> Result Json.Value Json.Parse.Problem` reads one value with optional whitespace around it. On malformed input it returns a `Problem` with the zero-based byte `offset` where parsing stopped and a `reason`:

| reason | at |
|---|---|
| `expected a value` | a byte that starts no value, also at the end of empty input |
| `invalid literal` | a misspelled `true`, `false` or `null` |
| `expected a digit` | a `-`, `.` or exponent with no digit after it |
| `leading zero` | a `0` followed by a digit |
| `unterminated string` | the end of the input inside a string |
| `control character in string` | a raw byte below 0x20 inside a string |
| `invalid escape` | the backslash of an unknown or short escape |
| `unpaired surrogate` | the backslash of a `\u` surrogate without its other half |
| `expected , or ]`, `expected , or }`, `expected :`, `expected a string key` | the byte where that was expected |
| `nesting deeper than 512` | the bracket or brace that opens the 513th nested array or object |
| `trailing input` | the first byte after the value that is not whitespace |

What the parser accepts:

- Numbers follow the grammar of RFC 8259: no `+`, no leading zeros, no leading or trailing dot, no `NaN` or `Infinity`.
- Whitespace is space, tab, LF and CR only. A byte order mark is not skipped and gives `expected a value`.
- `\uXXXX` takes upper or lower case hex digits. A high surrogate followed by a low one gives one scalar. A lone surrogate or a reversed pair gives `unpaired surrogate`. `\u0000` is allowed and gives U+0000.
- The input is a `Text`, so it is already valid UTF-8. Malformed UTF-8 is rejected wherever the text came from, such as `Files.read`.
- `Json.Parse.max_depth` is 512. Arrays and objects count toward the same depth.
