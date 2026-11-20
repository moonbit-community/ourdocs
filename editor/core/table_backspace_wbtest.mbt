///|
test "cell boundary Backspace skips merged coordinates and leaves an empty first cell" {
  let table : TableData = {
    rows: ["r1", "r2"],
    columns: [
      { id: "a", width: 160, },
      { id: "b", width: 160, },
      { id: "c", width: 160, },
    ],
    cells: {
      "table|r1|b": [
        Block::paragraph("merged", "Start"),
        Block::paragraph("tail", "End 😀"),
      ],
      "table|r2|b": [
        Text("heading", Heading(2), [{ text: "Keep", marks: [], }]),
      ],
    },
    header_row: false,
    header_column: false,
    fill_column: None,
    alignment: Center,
    cell_styles: Map([]),
    row_heights: Map([]),
    merges: [{ rows: ["r1"], columns: ["b", "c"], }],
  }
  let state = State::new({
    blocks: [Block::paragraph("before", "Before 😀"), Table("table", table)],
  }).unwrap()
  let document = state.snapshot().document
  for
    (source, target) in [
      ("table|r1|a|p", { block: "before", offset: "Before 😀".length(), }),
      ("table|r2|a|p", { block: "tail", offset: "End 😀".length(), }),
      ("heading", { block: "heading", offset: 0, }),
    ] {
    let start = document.offset_of({ block: source, offset: 0, })
    let next = state.apply(Select(start, start)).apply(Backspace)
    assert_eq(next.snapshot().selection, { anchor: target, focus: target, })
    assert_eq(next.snapshot().document, document)
    assert_true(next.operations().is_empty())
  }
  let at_start = State::new({ blocks: [Table("table", table)], }).unwrap()
  let next = at_start.apply(Backspace)
  assert_eq(next.snapshot().selection, at_start.snapshot().selection)
  assert_eq(next.snapshot().document, at_start.snapshot().document)
  assert_true(next.operations().is_empty())
}
