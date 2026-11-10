///|
test "nested captures preserve interpolation tokens and comment priority" {
  let ranges = color_ranges(
    [
      { start: 0, end: 20, name: "string", },
      { start: 4, end: 8, name: "function", },
      { start: 6, end: 10, name: "comment", },
      { start: 12, end: 14, name: "number", },
    ],
    2,
    18,
  )
  assert_eq(ranges, [
    { start: 2, end: 4, kind: 2, },
    { start: 4, end: 6, kind: 6, },
    { start: 6, end: 10, kind: 1, },
    { start: 10, end: 12, kind: 2, },
    { start: 12, end: 14, kind: 4, },
    { start: 14, end: 18, kind: 2, },
  ])
}

///|
test "capture sweep handles gaps ties adjacency and unknown names" {
  assert_eq(
    color_ranges(
      [
        { start: 8, end: 12, name: "keyword", },
        { start: 0, end: 4, name: "number", },
        { start: 0, end: 4, name: "type", },
        { start: 4, end: 6, name: "constructor", },
        { start: 0, end: 20, name: "variable", },
      ],
      0,
      20,
    ),
    [{ start: 0, end: 6, kind: 5, }, { start: 8, end: 12, kind: 3, }],
  )
}
