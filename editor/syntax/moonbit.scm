; Queries intentionally use the shared node vocabulary of the pinned grammar.
(comment) @comment
(string_literal) @string
(string_interpolation) @string
(multiline_string_literal) @string
(escape_sequence) @string.escape
(char_literal) @string
(integer_literal) @number
(float_literal) @number
(boolean_literal) @constant
(type_identifier) @type
(package_identifier) @module
(function_identifier) @function
["fn" "let" "mut" "pub" "priv" "if" "else" "match" "for" "in" "while" "return" "guard" "break" "continue" "struct" "enum" "trait" "type" "impl" "try" "catch" "raise" "async" "test"] @keyword
["(" ")" "[" "]" "{" "}" "=" "=>" "->"] @punctuation
