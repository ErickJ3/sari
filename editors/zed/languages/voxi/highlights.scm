; Zed lets a later pattern override an earlier one, so the general rules
; come first.

(identifier) @variable
(constructor) @constructor
(integer) @number
(float) @number
(comment) @comment
(operator) @operator
["=" ":" "." "|"] @operator
[","] @punctuation.delimiter
["(" ")" "[" "]"] @punctuation.bracket

(keyword) @keyword
["type" "class" "instance" "capability"] @keyword
((keyword) @keyword.operator
  (#any-of? @keyword.operator "and" "or" "not"))
((constructor) @boolean
  (#any-of? @boolean "True" "False"))

(string "\"" @string)
(string_content) @string
(escape_sequence) @string.escape
(interpolation
  "{" @punctuation.special
  "}" @punctuation.special)

(signature type: (type (constructor) @type))
(member_signature type: (type (constructor) @type))
(declaration name: (type (constructor) @type))
(variant (constructor) @type)
(variant name: (constructor) @constructor)
(_ (constructor) @type . "." . [(identifier) (constructor)])

(signature name: (identifier) @function)
(definition name: (identifier) @function parameter: _)
("." . (identifier) @property)
(member_signature name: (identifier) @property)
((constructor) . "." . (identifier) @function)
