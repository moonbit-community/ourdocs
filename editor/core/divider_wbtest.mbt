///|
test "divider insertion is atomic preserves content and focuses following prose" {
  let empty = State::new(Document::empty())
    .unwrap()
    .apply(InsertDivider)
    .snapshot()
  assert_eq(empty.document.leaves().map(leaf => leaf.kind), [Divider, Paragraph])
  assert_eq(empty.document.leaves()[0].runs, [])
  assert_eq(empty.document.leaves()[0].text, "\uFFFC")
  assert_eq(empty.selection.focus.block, empty.document.leaves()[1].id)
  assert_eq(empty.document.validate(), None)
  let full = State::new({ blocks: [Block::paragraph("p", "Keep 中文😀")], })
    .unwrap()
    .apply(InsertDivider)
    .snapshot()
  assert_eq(full.document.leaves().map(leaf => leaf.kind), [
    Paragraph,
    Divider,
    Paragraph,
  ])
  assert_eq(full.document.leaves()[0].text, "Keep 中文😀")
  assert_eq(full.document.leaves()[0].id, "p")
  let invalid : Document = {
    blocks: [Text("d", Divider, [{ text: "hidden", marks: [], }])],
  }
  assert_true(invalid.validate() is Some(_))
}

///|
test "display math insertion and editing preserve an atomic source block" {
  let initial = State::new({ blocks: [Block::paragraph("p", "Before")], }).unwrap()
  let inserted_state = initial
    .apply(Select(6, 6))
    .apply(InsertMathBlock("\\frac{a}{b}"))
  let inserted = inserted_state.snapshot()
  let leaves = inserted.document.leaves()
  assert_eq(leaves.map(leaf => leaf.kind), [
    Paragraph,
    MathBlock("\\frac{a}{b}"),
    Paragraph,
  ])
  assert_eq(leaves[1].runs, [])
  assert_eq(leaves[1].text, "\uFFFC")
  assert_eq(inserted.selection.focus.block, leaves[2].id)
  assert_eq(inserted.document.validate(), None)

  let edited = inserted_state
    .apply(Select(7, 8))
    .apply(SetMathBlock(leaves[1].id, "x^2 + y^2"))
  assert_eq(
    edited.snapshot().document.block(leaves[1].id),
    Some(Text(leaves[1].id, MathBlock("x^2 + y^2"), [])),
  )
  assert_eq(edited.operations(), [
    SetBlockKind(leaves[1].id, MathBlock("x^2 + y^2")),
  ])
  assert_eq(
    initial.apply(InsertMathBlock("x".repeat(4097))).snapshot(),
    initial.snapshot(),
  )
  assert_eq(
    initial.apply(InsertMathBlock("bad\u0000source")).snapshot(),
    initial.snapshot(),
  )
  assert_eq(
    initial
    .apply(
      InsertBlock({
        reference: "p",
        kind: MathBlock("x".repeat(4097)),
        after: true,
        quoted: false,
      }),
    )
    .snapshot(),
    initial.snapshot(),
  )
  assert_eq(
    initial.apply(SetKind(MathBlock("bad\u0000source"))).snapshot(),
    initial.snapshot(),
  )
  let oversized : Document = {
    blocks: [Text("bad", MathBlock("x".repeat(4097)), [])],
  }
  assert_true(oversized.validate() is Some(_))
  let nul_source : Document = {
    blocks: [Text("bad", MathBlock("bad\u0000source"), [])],
  }
  assert_true(nul_source.validate() is Some(_))
}

///|
test "divider shortcuts exclude paste composition and code" {
  for trigger in ["---", "***", "___"] {
    for finish in [" ", "\n"] {
      let state = State::new(Document::empty())
        .unwrap()
        .apply(Insert(trigger))
        .apply(Insert(finish))
      assert_eq(state.snapshot().document.leaves().map(leaf => leaf.kind), [
        Divider,
        Paragraph,
      ])
    }
  }
  let original = State::new(Document::empty()).unwrap()
  assert_eq(
    original.apply(PasteText("--- ")).snapshot().document.leaves()[0].kind,
    Paragraph,
  )
  assert_eq(
    original.apply(BeginComposition).apply(Insert("--- ")).snapshot().document.leaves()[0].kind,
    Paragraph,
  )
  assert_eq(
    original
    .apply(SetKind(CodeBlock("text")))
    .apply(Insert("---"))
    .apply(Insert(" "))
    .snapshot().document.leaves()[0].kind,
    CodeBlock("text"),
  )
  assert_eq(
    original.apply(SetReadOnly(true)).apply(InsertDivider).snapshot(),
    original.snapshot(),
  )
}

///|
test "divider deletion typing and Enter never create hidden content" {
  let doc : Document = {
    blocks: [
      Block::paragraph("a", "before"),
      Text("d", Divider, []),
      Block::paragraph("b", "after"),
    ],
  }
  let state = State::new(doc).unwrap()
  let selected = state.apply(Select(7, 8))
  assert_eq(
    selected.apply(Backspace).snapshot().document.leaves().map(leaf => leaf.id),
    ["a", "b"],
  )
  assert_eq(
    selected.apply(Insert("new")).snapshot().document.leaves()[1].kind,
    Paragraph,
  )
  assert_eq(
    selected.apply(Insert("new")).snapshot().document.leaves()[1].text,
    "new",
  )
  assert_eq(
    state.apply(Select(9, 9)).apply(Backspace).apply(Backspace).snapshot().document
    .leaves()
    .map(leaf => leaf.id),
    ["a", "b"],
  )
  assert_eq(
    state.apply(Select(6, 6)).apply(DeleteForward).snapshot().document
    .leaves()
    .map(leaf => leaf.id),
    ["a", "b"],
  )
  let entered = selected.apply(Insert("\n")).snapshot()
  assert_eq(entered.document.leaves().map(leaf => leaf.kind), [
    Paragraph,
    Divider,
    Paragraph,
    Paragraph,
  ])
  assert_eq(entered.selection.focus.block, entered.document.leaves()[2].id)
  let typed = state.apply(Select(8, 8)).apply(Insert("new")).snapshot().document
  assert_eq(typed.leaves().map(leaf => leaf.kind), [
    Paragraph,
    Divider,
    Paragraph,
    Paragraph,
  ])
  assert_eq(typed.leaves()[2].text, "new")
  let only = State::new({ blocks: [Text("d", Divider, [])], })
    .unwrap()
    .apply(Select(0, 1))
    .apply(Backspace)
    .snapshot().document
  assert_eq(only, { blocks: [Block::paragraph("d", "")], })
}

///|
test "deleting a divider before a table places the caret at the preceding text end" {
  let text = "Before 中文😀"
  let initial = State::new({
      blocks: [Block::paragraph("before", text), Text("rule", Divider, [])],
    })
    .unwrap()
    .apply(InsertTable("rule", true))
  let document = initial.snapshot().document
  let start = document.offset_of({ block: "rule", offset: 0, })
  let target = { block: "before", offset: text.length(), }
  for
    (selection, command) in [
      (Select(start, start + 1), Backspace),
      (Select(start + 1, start), DeleteForward),
      (Select(text.length(), text.length()), DeleteForward),
      (Select(0, 0), DeleteBlock("rule")),
    ] {
    let next = initial.apply(selection).apply(command)
    assert_eq(next.snapshot().selection, { anchor: target, focus: target, })
    assert_eq(next.snapshot().document.blocks, [
      document.blocks[0],
      document.blocks[2],
    ])
    assert_eq(next.operations(), [RemoveTextBlock("rule")])
  }
}

///|
test "cut at divider boundaries preserves the unselected atomic block" {
  let doc : Document = {
    blocks: [
      Block::paragraph("a", "ab"),
      Text("d", Divider, []),
      Block::paragraph("b", "cd"),
    ],
  }
  let before = State::new(doc).unwrap().apply(Replace(0, 3, "")).snapshot().document
  assert_true(
    before.leaves().any(leaf => leaf.id == "d" && leaf.kind == Divider),
  )
  let after = State::new(doc).unwrap().apply(Replace(4, 7, "")).snapshot().document
  assert_true(
    after.leaves().any(leaf => leaf.id == "d" && leaf.kind == Divider),
  )
  let fragment : Fragment = {
    version: 1,
    open_start: false,
    open_end: false,
    blocks: [Block::paragraph("x", "new")],
  }
  for (start, end) in [(0, 3), (4, 7)] {
    let pasted = State::new(doc)
      .unwrap()
      .apply(Select(start, end))
      .apply(PasteFragment(fragment))
      .snapshot().document
    assert_eq(pasted.leaves().filter(leaf => leaf.kind == Divider).length(), 1)
    assert_true(
      pasted.leaves().any(leaf => leaf.id == "d" && leaf.kind == Divider),
    )
  }
}

///|
test "clipboard boundary-only ranges do not copy an adjacent divider" {
  let doc : Document = {
    blocks: [
      Block::paragraph("a", "ab"),
      Text("d", Divider, []),
      Block::paragraph("b", "cd"),
    ],
  }
  let before = State::new(doc)
    .unwrap()
    .apply(Select(0, 3))
    .snapshot()
    .fragment()
    .unwrap()
  assert_eq(before.blocks, [
    Text("clip:0", Paragraph, [{ text: "ab", marks: [], }]),
  ])
  let after = State::new(doc)
    .unwrap()
    .apply(Select(4, 7))
    .snapshot()
    .fragment()
    .unwrap()
  assert_eq(after.blocks, [
    Text("clip:0", Paragraph, [{ text: "cd", marks: [], }]),
  ])
}

///|
test "divider clipboard keeps structure without object replacement characters" {
  let doc : Document = {
    blocks: [
      Block::paragraph("a", "before"),
      Text("d", Divider, []),
      Block::paragraph("b", "after"),
    ],
  }
  let selected = State::new(doc).unwrap().apply(Select(7, 8)).snapshot()
  let fragment = selected.fragment().unwrap()
  assert_eq(fragment.blocks, [Text("clip:0", Divider, [])])
  assert_eq(fragment.plain_text(), "---")
  assert_true(fragment.html().contains("<hr>"))
  let pasted = State::new(Document::empty())
    .unwrap()
    .apply(PasteFragment(fragment))
    .snapshot().document
  assert_eq(pasted.validate(), None)
  assert_eq(pasted.leaves()[0].kind, Divider)
  let code = State::new(Document::empty())
    .unwrap()
    .apply(SetKind(CodeBlock("text")))
    .apply(PasteFragment(fragment))
    .snapshot().document
  assert_eq(code.leaves()[0].text, "---")
}
