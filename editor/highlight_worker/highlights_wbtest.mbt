///|
test "interpolation retains the distinct token colors in the viewport" {
  let ranges = color_token_ranges(
    [
      { start: 0, end: 4, name: "string", },
      { start: 4, end: 6, name: "punctuation.special", },
      { start: 6, end: 10, name: "function.call", },
      { start: 10, end: 12, name: "number", },
      { start: 12, end: 13, name: "punctuation.special", },
      { start: 13, end: 20, name: "string", },
    ],
    2,
    18,
  )
  assert_eq(ranges, [
    { start: 2, end: 4, kind: 2, },
    { start: 4, end: 6, kind: 7, },
    { start: 6, end: 10, kind: 6, },
    { start: 10, end: 12, kind: 4, },
    { start: 12, end: 13, kind: 7, },
    { start: 13, end: 18, kind: 2, },
  ])
}

///|
test "token colors merge adjacent roles and leave gaps for neutral text" {
  assert_eq(
    color_token_ranges(
      [
        { start: 0, end: 4, name: "type", },
        { start: 4, end: 6, name: "constructor", },
        { start: 6, end: 8, name: "variable", },
        { start: 8, end: 12, name: "keyword", },
      ],
      0,
      20,
    ),
    [{ start: 0, end: 6, kind: 5, }, { start: 8, end: 12, kind: 3, }],
  )
}
