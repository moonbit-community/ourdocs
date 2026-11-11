///|
test "trailing paragraph appends outside every final block and quote" {
  for
    kind in [
      Paragraph,
      Heading(2),
      BulletedList,
      NumberedList,
      CodeBlock("moonbit"),
      Divider,
    ] {
    for quoted in [false, true] {
      for text in ["", "Keep 中文😀"] {
        let block : Block = Text(
          "last",
          kind,
          if text.is_empty() || kind == Divider {
            []
          } else {
            [{ text, marks: [], }]
          },
        )
        let doc : Document = {
          blocks: [
            Block::paragraph("before", "Before"),
            if quoted {
              Quote("q", [Quote("nested", [block])])
            } else {
              block
            },
          ],
        }
        let state = State::new(doc)
          .unwrap()
          .apply(Select(0, 3))
          .apply(EnsureTrailingParagraph)
        let snapshot = state.snapshot()
        let reused = kind == Paragraph && text.is_empty() && !quoted
        assert_eq(snapshot.document.has_trailing_paragraph(), true)
        assert_eq(snapshot.document.validate(), None)
        assert_eq(
          snapshot.document.leaves().length(),
          if reused {
            2
          } else {
            3
          },
        )
        let last = snapshot.document.leaves().last().unwrap()
        assert_eq(last.kind, Paragraph)
        assert_eq(last.text, "")
        assert_eq(snapshot.document.quote_paths()[last.id], [])
        assert_eq(snapshot.selection.anchor, { block: last.id, offset: 0, })
        assert_eq(snapshot.selection.anchor, snapshot.selection.focus)
        assert_eq(snapshot.marks, [])
        if reused {
          assert_true(state.operations().is_empty())
          assert_eq(snapshot.document, doc)
        } else {
          assert_eq(
            snapshot.document.blocks[:doc.blocks.length()].to_owned(),
            doc.blocks,
          )
        }
        let again = state.apply(EnsureTrailingParagraph)
        assert_eq(again.snapshot(), snapshot)
        assert_true(again.operations().is_empty())
      }
    }
  }
}

///|
test "trailing focus clears typing marks and respects composition and read only" {
  let state = State::new(Document::empty()).unwrap().apply(ToggleMark(Bold))
  let focus = state.apply(EnsureTrailingParagraph)
  assert_eq(focus.snapshot().marks, [])
  assert_true(focus.operations().is_empty())
  let read_only = state.apply(SetReadOnly(true))
  assert_eq(
    read_only.apply(EnsureTrailingParagraph).snapshot(),
    read_only.snapshot(),
  )
  let composing = state.apply(BeginComposition)
  assert_eq(
    composing.apply(EnsureTrailingParagraph).snapshot(),
    composing.snapshot(),
  )
}
