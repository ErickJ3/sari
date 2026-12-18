; Zed and Neovim let a later pattern override an earlier one, so the general rules
; come first.

(identifier) @variable
(constructor) @constructor
(integer) @number
(float) @number
(comment) @comment
[
  "|>" ">>" "<<" "->" "=>" "==" "!=" "<=" ">=" "++"
  "|" "\\" "+" "-" "*" "/" "%" "<" ">" "=" ":" "."
] @operator
[","] @punctuation.delimiter
["(" ")" "[" "]"] @punctuation.bracket
(unit) @constant.builtin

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
  "}" @punctuation.special) @embedded

(signature type: (type (constructor) @type))
(member_signature type: (type (constructor) @type))
(declaration name: (type (constructor) @type))
(variant (constructor) @type)
(variant name: (constructor) @constructor)
(_ (constructor) @type . "." . [(identifier) (constructor)])

(_ parameter: (identifier) @variable.parameter)
(_ parameter: (parenthesized (identifier) @variable.parameter))
(_ parameter: (parenthesized (parenthesized (identifier) @variable.parameter)))
(_ parameter: (bracketed (identifier) @variable.parameter))
(arm pattern: (identifier) @variable.parameter)
(arm pattern: (parenthesized (identifier) @variable.parameter))
(arm pattern: (parenthesized (parenthesized (identifier) @variable.parameter)))
(arm pattern: (bracketed (identifier) @variable.parameter))

(local_definition name: (identifier) @variable.member)
(signature name: (identifier) @function)
(definition name: (identifier) @function)
(local_definition name: (identifier) @function parameter: _)
("." . (identifier) @property)
(member_signature name: (identifier) @property)
((keyword) @_with . (identifier) @property . "=" (#eq? @_with "with"))
((operator) @_comma . (identifier) @property . "=" (#eq? @_comma ","))
((constructor) . "." . (identifier) @function)

((identifier) @variable.special
  (#eq? @variable.special "_"))
