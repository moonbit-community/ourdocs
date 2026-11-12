///|
test "Backspace at text-block start resets type before removing any content" {
  for kind in [Heading(1), Heading(2), Heading(3), CodeBlock("moonbit")] {
    for text in ["", "Keep 中文😀"] {
      for prefix in [false, true] {
        let blocks = if prefix {
          [Block::paragraph("before", "Before")]
        } else {
          []
        }
        blocks.push(
          Text(
            "target",
            kind,
            if text.is_empty() {
              []
            } else {
              [{ text, marks: [], }]
            },
          ),
        )
        let state = State::new({ blocks, }).unwrap()
        let start = state.snapshot().document.leaves().last().unwrap().start
        let converted = state.apply(Select(start, start)).apply(Backspace)
        let leaf = converted.snapshot().document.leaves().last().unwrap()
        assert_eq(leaf.id, "target")
        assert_eq(leaf.kind, Paragraph)
        assert_eq(leaf.text, text)
        assert_eq(converted.snapshot().selection.focus.offset, 0)
        if prefix {
          assert_eq(
            converted.apply(Backspace).snapshot().document.leaves().length(),
            1,
          )
        }
      }
    }
  }
}

///|
test "quote-start Backspace lifts only the active block and keeps siblings quoted" {
  let state = State::new({
    blocks: [
      Quote("q", [
        Block::paragraph("a", "First"),
        Block::paragraph("b", "Keep"),
        Block::paragraph("c", "Last"),
      ]),
    ],
  }).unwrap()
  let lifted = state.apply(Select(6, 6)).apply(Backspace).snapshot()
  assert_eq(lifted.document.leaves().map(leaf => leaf.text), [
    "First", "Keep", "Last",
  ])
  assert_eq(lifted.document.quote_paths()["a"], ["q"])
  assert_true(lifted.document.quote_paths()["b"].is_empty())
  assert_eq(lifted.document.quote_paths()["c"].length(), 1)
  assert_true(lifted.document.validate() is None)
}
