// Lenient grammar for highlighting: a file is a list of lines, each a flat run
// of tokens, with a few line shapes recognised (signatures, definitions,
// declarations, variants). Indentation is not tracked beyond "column 0 or not".

const operators = [
  '|>', '>>', '<<', '->', '=>', '==', '!=', '<=', '>=', '++',
  '|', ',', '\\', '+', '-', '*', '/', '%', '<', '>',
];

module.exports = grammar({
  name: 'voxi',

  word: $ => $.identifier,

  extras: $ => [/[ \t\r]/, $.comment],

  conflicts: $ => [
    [$.definition, $._token],
    [$.signature, $._token],
    [$.member_signature, $._token],
  ],

  rules: {
    source_file: $ => seq(
      optional($._top_line),
      repeat(choice(
        seq($._newline, optional($._top_line)),
        seq($._indented_newline, optional($._inner_line)),
      )),
    ),

    _newline: _ => /\n/,
    _indented_newline: _ => /\n[ \t\r]+/,

    _top_line: $ => choice(
      $.signature,
      $.definition,
      $.declaration,
      $._tokens,
    ),

    _inner_line: $ => choice(
      $.member_signature,
      $.definition,
      $.variant,
      $._tokens,
    ),

    signature: $ => seq(field('name', $.identifier), ':', field('type', $.type)),
    member_signature: $ => seq(field('name', $.identifier), ':', field('type', $.type)),
    type: $ => repeat1($._token),

    definition: $ => prec.dynamic(1, seq(
      field('name', $.identifier),
      repeat(field('parameter', $._token)),
      '=',
      repeat($._token),
    )),

    declaration: $ => seq(
      choice('type', 'class', 'instance', 'capability'),
      field('name', $.type),
      optional(seq('=', repeat($._token))),
    ),

    variant: $ => prec(1, seq(choice('=', '|'), field('name', $.constructor), repeat($._token))),

    _tokens: $ => repeat1(choice($._token, '=', ':')),

    _token: $ => choice(
      $.identifier,
      $.constructor,
      $.integer,
      $.float,
      $.string,
      $.keyword,
      $.operator,
      '.',
      $.parenthesized,
      $.bracketed,
    ),

    parenthesized: $ => seq('(', repeat($._nested), ')'),
    bracketed: $ => seq('[', repeat($._nested), ']'),
    _nested: $ => choice($._token, '=', ':', $._newline, $._indented_newline),

    keyword: _ => choice(
      'use', 'as', 'test', 'when', 'is', 'if', 'then', 'else', 'with', 'where',
      'try', 'and', 'or', 'not',
    ),

    operator: _ => choice(...operators),

    identifier: _ => /[a-z_][A-Za-z0-9_]*/,
    constructor: _ => /[A-Z][A-Za-z0-9_]*/,
    integer: _ => /-?[0-9][0-9_]*/,
    float: _ => /-?[0-9][0-9_]*\.[0-9]+/,

    string: $ => seq(
      '"',
      repeat(choice(
        $.string_content,
        $.escape_sequence,
        $.interpolation,
      )),
      token.immediate('"'),
    ),
    string_content: _ => token.immediate(prec(1, /[^"\\{\n]+/)),
    escape_sequence: _ => token.immediate(/\\./),
    interpolation: $ => seq(token.immediate('{'), repeat(choice($._token, '=', ':')), '}'),

    comment: _ => token(seq('--', /[^\n]*/)),
  },
});
