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

///|
test "Backspace at an atomic boundary selects before deleting for images and dividers" {
  let image : ImageAttributes = {
    attachment_id: "att-" + "a".repeat(32),
    alt: "Image",
    width_percent: 100,
    dimensions: None,
  }
  for kind in [Divider, Image(image)] {
    for suffix in ["", "Keep"] {
      let state = State::new({
        blocks: [Text("object", kind, []), Block::paragraph("after", suffix)],
      }).unwrap()
      let selected = state.apply(Select(2, 2)).apply(Backspace)
      assert_eq(selected.snapshot().document, state.snapshot().document)
      assert_eq(selected.snapshot().selection.anchor, {
        block: "object",
        offset: 0,
      })
      assert_eq(selected.snapshot().selection.focus, {
        block: "object",
        offset: 1,
      })
      let removed = selected.apply(Backspace).snapshot()
      assert_eq(removed.document.leaves().length(), 1)
      assert_eq(removed.document.leaves()[0].id, "after")
      assert_eq(removed.document.leaves()[0].text, suffix)
      let at_end = state.apply(Select(1, 1)).apply(Backspace)
      assert_eq(at_end.snapshot().document, state.snapshot().document)
      assert_eq(at_end.snapshot().selection, selected.snapshot().selection)
    }
  }
}
