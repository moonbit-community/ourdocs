///|
test "Backspace enters a preceding container by its final leaf without merging scopes" {
  for kind in [Paragraph, Divider, Image(test_image_attrs())] {
    for nested in [false, true] {
      for text in ["", "Keep"] {
        let last = Text(
          "last",
          kind,
          if kind.is_atomic() {
            []
          } else {
            [{ text: "Quoted", marks: [], }]
          },
        )
        let quote = deletion_scope(last, if nested { 2 } else { 1 })
        let doc : Document = {
          blocks: [quote, Block::paragraph("after", text)],
        }
        let initial = State::new(doc).unwrap()
        let at = doc.leaves().last().unwrap().start
        let next = initial.apply(Select(at, at)).apply(Backspace)
        assert_eq(
          next.snapshot().document.quote_paths()["last"],
          doc.quote_paths()["last"],
        )
        assert_eq(next.snapshot().selection.focus, {
          block: "last",
          offset: if kind.is_atomic() {
            1
          } else {
            6
          },
        })
        assert_eq(next.snapshot().selection.anchor, {
          block: "last",
          offset: if kind.is_atomic() {
            0
          } else {
            6
          },
        })
        if text.is_empty() {
          assert_eq(next.snapshot().document.blocks, [quote])
        } else {
          assert_eq(next.snapshot().document, doc)
          assert_true(next.operations().is_empty())
        }
        assert_eq(next.snapshot().document.validate(), None)
      }
    }
  }
}

///|
test "deleting an empty paragraph before a container keeps the backward caret outside it" {
  for kind in [Paragraph, BulletedList, Divider] {
    let previous = Text(
      "previous",
      kind,
      if kind.is_atomic() {
        []
      } else {
        [{ text: "Before", marks: [], }]
      },
    )
    let doc : Document = {
      blocks: [
        previous,
        Block::paragraph("empty", ""),
        Quote("q", [Block::paragraph("quoted", "Quoted")]),
      ],
    }
    let initial = State::new(doc).unwrap()
    let at = doc.leaves()[1].start
    let next = initial.apply(Select(at, at)).apply(Backspace)
    assert_eq(next.snapshot().document.blocks, [previous, doc.blocks[2]])
    assert_eq(next.snapshot().selection.focus, {
      block: "previous",
      offset: if kind.is_atomic() {
        1
      } else {
        6
      },
    })
    assert_eq(next.snapshot().selection.anchor.block, "previous")
    assert_eq(next.snapshot().document.quote_paths()["quoted"], ["q"])
  }
}

///|
test "forward boundary navigation enters the next scope without shared mutations" {
  for kind in [Paragraph, Divider, Image(test_image_attrs())] {
    let doc : Document = {
      blocks: [
        Block::paragraph("before", "Before"),
        Quote("q", [
          Text(
            "next",
            kind,
            if kind.is_atomic() {
              []
            } else {
              [{ text: "Quoted", marks: [], }]
            },
          ),
        ]),
      ],
    }
    let state = State::new(doc).unwrap().apply(Select(6, 6))
    let next = state.apply(DeleteForward)
    assert_eq(next.snapshot().document, doc)
    assert_eq(next.snapshot().selection.anchor, { block: "next", offset: 0, })
    assert_eq(next.snapshot().selection.focus, {
      block: "next",
      offset: if kind.is_atomic() {
        1
      } else {
        0
      },
    })
    assert_true(next.operations().is_empty())
  }
}
