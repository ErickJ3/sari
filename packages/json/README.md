# Json

A JSON parser, encoder and typed readers written in Sari, following RFC 8259. A program requires it as a path package:

```text
package Shop
require Json path "../sari/packages/json"
```

## Modules

- `Json` holds the value type, its accessors and the encoder.
- `Json.Parse` holds the parser.
- `Json.Read` holds the typed readers.
- `Tests.sari` holds the tests. It is private to the package.

## Values

```sari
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

## Encoding

`Json.encode : Json.Value -> Text` writes a value as compact JSON: no whitespace, members in their stored order, duplicates included, and each number by its kept spelling, so `12345678901234567890` and `1.50E+2` come out as they went in. A string escapes `"` and `\` with a backslash, writes backspace, form feed, LF, CR and tab as `\b`, `\f`, `\n`, `\r` and `\t`, and every other byte below 0x20 as `\u00XX` with lower-case hex digits. Nothing else is escaped: `/`, DEL and every non-ASCII scalar are written as their UTF-8 bytes. Encoding takes time linear in the length of the output, whatever the nesting.

For every value `v` that `Json.Parse.parse` gives, `parse (encode v) == Ok v`. `encode` of a parsed text is its canonical form: the same text without whitespace and with each string escaped as above. Numbers are not normalized, so `1.0` and `1` stay distinct. The encoder trusts the spelling of a `Number`: one built by hand must hold a JSON number, or the output is not JSON.

## Reading

`Json.Read` turns a value into typed data. A reader is a function `Json.Value -> Result a Json.Read.Error`:

| reader | reads |
|---|---|
| `text`, `bool` | a string, a boolean |
| `int`, `float` | a number, as `Json.to_int` and `Json.to_float` read it |
| `list read` | an array, each element with `read` |
| `field key read` | the member `key` of an object, with `read`; the first one when the key repeats |
| `optional key read` | the same, as a `Maybe`: `Nothing` when the member is absent or `null` |
| `index n read` | the element `n` of an array, counting from 0 |

A failure is an `Error` with the `path` to the value that failed, a list of `Key` and `Index` steps from the root, the type it `expected` and what it `found`. `Json.Read.describe` prints it:

```text
expected Int at $.items[1].count, found String
expected a value at $.items[2].count, found nothing
expected Int at $.price, found Number 1.5
```

`found` is the kind of the value (`Null`, `Boolean`, `Number` with its spelling, `String`, `Array`, `Object`), or `nothing` for a missing member or an index past the end. A key that is not a letter or `_` followed by letters, digits and `_` is printed as a JSON string in brackets: `$["unit price"]`.

A record reads one field per line with `try`, and a list of records with `list`:

```sari
use Json
use Json.Read as Read

type Item =
  name : Text
  count : Int

item : Json.Value -> Result Item Read.Error
item value =
  name = try Read.field "name" Read.text value
  count = try Read.field "count" Read.int value
  Ok (Item name count)

items : Json.Value -> Result (List Item) Read.Error
items value = Read.field "items" (Read.list item) value
```

A program with an error type of its own takes these failures with `Result.map_error`, as `examples/stock` does: `stock value |> Result.map_error Shape`.
