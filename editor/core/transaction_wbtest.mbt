///|
fn make() -> State {
  State::new({
    blocks: [
      Block::paragraph("a", "Hello"),
      Quote("q", [
        Text("b", Heading(2), [{ text: "world", marks: [Bold], }]),
        Block::paragraph("c", "last"),
      ]),
    ],
  }).unwrap()
}

///|
test "inline-code caret sides choose typing marks and backspace crosses without an edit" {
  let original = State::new({
    blocks: [
      Text("a", Paragraph, [
        { text: "L", marks: [Italic], },
        { text: "c", marks: [Code], },
        { text: "d", marks: [Bold, Code], },
        { text: "R", marks: [Bold], },
      ]),
    ],
  }).unwrap()
  let edges : Array[(Int32, Array[Mark], Array[Mark], Bool)] = [
    (1, [Italic], [Code], false),
    (3, [Bold, Code], [Bold], true),
  ]
  for edge in edges {
    let (offset, before, after, left_inside) = edge
    let right = original.apply(SelectInlineCodeBoundary(offset, !left_inside))
    assert_eq(right.current.marks, after)
    let left = right.apply(Backspace)
    assert_eq(left.current.selection, right.current.selection)
    assert_eq(left.operations(), [])
    assert_eq(left.current.document, original.current.document)
    assert_eq(left.current.marks, before)
    assert_eq(
      left.current,
      original.apply(SelectInlineCodeBoundary(offset, left_inside)).current,
    )
    for entry in [(left, before), (right, after)] {
      let (state, expected) = entry
      let typed = state.apply(InputText(offset, offset, "X"))
      assert_true(
        typed.operations is [ReplaceRange(_, _, "X", marks, [])] &&
        marks == expected,
      )
    }
    assert_eq(left.apply(Backspace).current.document.plain_text().length(), 3)
  }
  let seam = original.apply(Select(2, 2)).apply(Backspace)
  assert_eq(seam.current.document.plain_text(), "LdR")
}

///|
test "block movement preserves rich leaves and selection while adopting target ancestry" {
  let original = make().apply(Select(7, 9))
  let moved = original.apply(MoveBlock("b", "a", false))
  assert_eq(moved.current.document.leaves().map(leaf => leaf.id), [
    "b", "a", "c",
  ])
  assert_eq(
    moved.current.document.leaves()[0].runs,
    original.current.document.leaves()[1].runs,
  )
  assert_eq(moved.current.document.quote_paths()["b"], [])
  assert_eq(moved.current.selection, original.current.selection)
  assert_eq(moved.current.document.validate(), None)
  assert_true(moved.operations[0] is MoveTextBlock("b", "a", false))
  let quoted = moved.apply(MoveBlock("b", "c", true))
  assert_eq(quoted.current.document.quote_paths()["b"], ["q"])
  assert_eq(quoted.current.document.validate(), None)
}

///|
test "invalid adjacent read-only and composing moves emit no shared operations" {
  let state = make()
  for
    command in [
      MoveBlock("a", "a", false),
      MoveBlock("missing", "a", true),
      MoveBlock("a", "missing", false),
      MoveBlock("b", "c", false),
    ] {
    let next = state.apply(command)
    assert_eq(next.current, state.current)
    assert_true(next.operations.is_empty())
  }
  for guarded in [state.apply(SetReadOnly(true)), state.apply(BeginComposition)] {
    let next = guarded.apply(MoveBlock("c", "a", false))
    assert_eq(next.current, guarded.current)
    assert_true(next.operations.is_empty())
  }
}

///|
test "schema validation and normalization protect block identities and links" {
  assert_true(State::new({ blocks: [], }) is Err(_))
  assert_true(State::new({ blocks: [Quote("q", [])], }) is Err(_))
  assert_true(
    State::new({
      blocks: [Block::paragraph("a", ""), Block::paragraph("a", "")],
    })
    is Err(_),
  )
  assert_true(State::new({ blocks: [Text("a", Heading(5), [])], }) is Err(_))
  assert_true(
    State::new({ blocks: [Block::paragraph("a", "two\nlines")], }) is Err(_),
  )
  assert_false(safe_link("javascript:alert(1)"))
  assert_true(safe_link("https://example.com"))
  let state = make()
  assert_eq(state.current.document.plain_text(), "Hello\nworld\nlast")
  assert_eq(state.current.document.point_at(7), { block: "b", offset: 1, })
  assert_eq(state.current.document.offset_of({ block: "c", offset: 99, }), 16)
}

///|
test "cross-container replacement preserves start identity, suffix marks, and valid tree" {
  let state = make().apply(Replace(3, 8, "!\nnew"))
  assert_eq(state.current.document.plain_text(), "Hel!\nnewrld\nlast")
  assert_eq(state.current.document.leaves()[0].id, "a")
  assert_eq(state.current.document.leaves()[1].runs.last().unwrap().marks, [
    Bold,
  ])
  assert_eq(state.current.selection.focus.offset, 3)
  assert_eq(state.current.document.validate(), None)
  assert_eq(state.operations.length(), 1)
  assert_true(state.operations[0] is ReplaceRange(_, _, _, _, _))
}

///|
test "split and merge keep marks and create unique IDs across edits" {
  let state = make().apply(Select(8, 8)).apply(Insert("\n"))
  assert_eq(state.current.document.plain_text(), "Hello\nwo\nrld\nlast")
  assert_eq(state.current.document.leaves()[1].id, "b")
  assert_eq(state.current.document.leaves()[2].kind, Heading(2))
  assert_eq(state.current.document.leaves()[2].runs[0].marks, [Bold])
  assert_eq(
    state.apply(Replace(8, 9, "")).current.document,
    make().current.document,
  )
  let next = state.apply(Undo).apply(Insert("\n"))
  assert_true(
    state.current.document.leaves()[2].id !=
    next.current.document.leaves()[3].id,
  )
  assert_true(next.operations[0] is ReplaceRange(_, _, _, _, _))
}

///|
test "mark transactions split runs, normalize adjacent text, and preserve selection direction" {
  let state = make().apply(Select(4, 1)).apply(ToggleMark(Italic))
  assert_eq(state.current.document.leaves()[0].runs.length(), 3)
  assert_eq(state.current.document.leaves()[0].runs[1], {
    text: "ell",
    marks: [Italic],
  })
  assert_eq(state.current.selection.anchor.offset, 4)
  assert_eq(
    state.apply(ToggleMark(Italic)).current.document,
    make().current.document,
  )
  let link = state.apply(ToggleMark(Link("https://example.com")))
  assert_eq(link.apply(RemoveLink).current.document, state.current.document)
  assert_eq(
    state.apply(ToggleMark(Link("javascript:x"))).current,
    state.current,
  )
  let typing = make()
    .apply(Select(5, 5))
    .apply(ToggleMark(Code))
    .apply(Insert("!"))
  assert_eq(typing.current.document.leaves()[0].runs.last().unwrap().marks, [
    Code,
  ])
}

///|
test "continuing after a link retains other marks without extending the link" {
  let link = Link("https://example.com")
  let linked : Array[Run] = [
    { text: "Al", marks: [link], },
    { text: "pha", marks: [Bold, link], },
  ]
  for suffix in ["", " before"] {
    let state = State::new({
      blocks: [Text("p", Paragraph, [..linked, { text: suffix, marks: [], }])],
    }).unwrap()
    let inside = state.apply(Select(2, 2)).apply(Insert("x"))
    assert_eq(inside.snapshot().document.leaves()[0].runs[0], {
      text: "Alx",
      marks: [link],
    })
    let continued = state
      .apply(Select(5, 5))
      .apply(InputText(5, 5, " after"))
      .apply(Insert("!"))
    let expected : Array[Run] = [..linked, { text: " after!", marks: [Bold], }]
    if !suffix.is_empty() {
      expected.push({ text: suffix, marks: [], })
    }
    assert_eq(continued.snapshot().document.leaves()[0].runs, expected)
  }
}

///|
test "quote commands wrap siblings, unwrap containers, and exit empty quotes" {
  let original = State::new({
    blocks: [Block::paragraph("a", "one"), Block::paragraph("b", "two")],
  }).unwrap()
  let quoted = original.apply(Select(0, 7)).apply(ToggleQuote)
  assert_true(
    quoted.current.document.blocks[0] is Quote(_, children) &&
    children.length() == 2,
  )
  assert_eq(
    quoted.apply(ToggleQuote).current.document,
    original.current.document,
  )
  let empty = State::new({ blocks: [Quote("q", [Block::paragraph("a", "")])], }).unwrap()
  assert_eq(empty.apply(Insert("\n")).current.document.blocks, [
    Block::paragraph("a", ""),
  ])
}

///|
test "IME composition state and read-only mutation guards stay local" {
  let state = State::new(Document::empty()).unwrap()
  let composing = state
    .apply(BeginComposition)
    .apply(Replace(0, 0, "n"))
    .apply(Replace(0, 1, "ni"))
    .apply(Replace(0, 2, "你"))
  assert_true(composing.is_composing())
  let committed = composing.apply(EndComposition)
  assert_false(committed.is_composing())
  assert_true(committed.operations.is_empty())
  assert_eq(committed.current.document.plain_text(), "你")
  let read_only_state = committed.apply(SetReadOnly(true))
  for command in [Insert("!"), Backspace, ToggleMark(Bold), ToggleQuote, Undo] {
    assert_eq(read_only_state.apply(command).current, read_only_state.current)
  }
}

///|
test "UTF-16 positions preserve surrogate pairs and external snapshots cannot mutate the editing state" {
  let original = State::new({ blocks: [Block::paragraph("a", "a🚀b")], }).unwrap()
  assert_eq(original.current.document.point_at(2).offset, 1)
  assert_eq(
    original.apply(Select(3, 3)).apply(Backspace).current.document.plain_text(),
    "ab",
  )
  assert_eq(
    original.apply(Select(1, 1)).apply(DeleteForward).current.document.plain_text(),
    "ab",
  )
  let snapshot = original.snapshot()
  snapshot.document.blocks.clear()
  assert_eq(original.current.document.plain_text(), "a🚀b")
  let second = State::new(Document::empty())
    .unwrap()
    .apply(Insert("independent"))
  assert_true(original.operations.is_empty())
  assert_eq(second.current.document.plain_text(), "independent")
}

///|
test "multi-line paste normalizes line endings and full deletion leaves one valid paragraph" {
  let state = make().apply(Select(0, 16)).apply(Insert("a\r\nb\rc"))
  assert_eq(state.current.document.plain_text(), "a\nb\nc")
  let empty = state.apply(Select(0, 99)).apply(Insert(""))
  assert_eq(empty.current.document.plain_text(), "")
  assert_eq(empty.current.document.leaves().length(), 1)
  assert_eq(empty.current.document.validate(), None)
}
