///|
fn nested_fixture() -> State {
  State::new({
    blocks: [
      Text("a", NumberedList, [{ text: "Alpha", marks: [Bold], }]),
      Text("b", NumberedList, [{ text: "Bravo", marks: [], }]),
      Text("c", NumberedList, [{ text: "Charlie", marks: [], }]),
      Text("d", NumberedList, [{ text: "Delta", marks: [], }]),
    ],
  }).unwrap()
}

///|
test "Tab indents siblings with descendants and Shift Tab restores the subtree" {
  let state = nested_fixture().apply(Select(6, 6)).apply(IndentList)
  assert_eq(
    state.current.document.leaves().map(leaf => leaf.kind.list_depth()),
    [0, 1, 0, 0],
  )
  let nested = state.apply(Select(12, 12)).apply(IndentList).apply(IndentList)
  assert_eq(
    nested.current.document.leaves().map(leaf => leaf.kind.list_depth()),
    [0, 1, 2, 0],
  )
  let parent = nested.apply(Select(6, 6)).apply(OutdentList)
  assert_eq(
    parent.current.document.leaves().map(leaf => leaf.kind.list_depth()),
    [0, 0, 1, 0],
  )
  assert_eq(parent.current.document.list_subtree("b"), ["b", "c"])
  assert_eq(nested.current.selection.focus.block, "c")
  assert_eq(
    nested.current.document.plain_text(),
    "Alpha\nBravo\nCharlie\nDelta",
  )
  assert_eq(nested_fixture().apply(IndentList).operations, [])
  assert_eq(nested.apply(SetReadOnly(true)).apply(IndentList).operations, [])
  assert_eq(nested.apply(BeginComposition).apply(OutdentList).operations, [])
}

///|
test "list type conversion and empty item continuation preserve nested levels" {
  let nested = nested_fixture().apply(Select(6, 6)).apply(IndentList)
  let converted = nested.apply(SetKind(BulletedList))
  assert_eq(converted.current.document.leaves()[1].kind, NestedList(false, 1))
  let split = converted.apply(Select(11, 11)).apply(Insert("\n"))
  assert_eq(split.current.document.leaves()[2].kind, NestedList(false, 1))
  let continued = split.apply(Insert("\n"))
  assert_eq(continued.current.document.leaves()[1:4].map(leaf => leaf.kind), [
    NestedList(false, 1),
    NestedList(false, 1),
    NestedList(false, 1),
  ])
  assert_eq(
    continued.current.selection.focus.block,
    continued.current.document.leaves()[3].id,
  )
  let backspace = nested.apply(Backspace)
  assert_eq(
    backspace.current.document.plain_text(),
    nested.current.document.plain_text(),
  )
  assert_eq(backspace.current.document, nested.current.document)
}

///|
test "Backspace removes an empty list item and preserves its neighbors and children" {
  let state = State::new({
    blocks: [
      Text("root", BulletedList, [{ text: "Parent", marks: [], }]),
      Text("before", NestedList(false, 1), [{ text: "Before", marks: [], }]),
      Text("empty", NestedList(false, 1), []),
      Text("child", NestedList(false, 2), [{ text: "Child", marks: [Bold], }]),
      Text("after", NestedList(false, 1), [{ text: "After", marks: [], }]),
    ],
  }).unwrap()
  let at = state.current.document.leaves()[2].start
  let deleted = state.apply(Select(at, at)).apply(Backspace)
  let leaves = deleted.current.document.leaves()
  assert_eq(leaves.map(leaf => leaf.id), ["root", "before", "child", "after"])
  assert_eq(leaves.map(leaf => leaf.kind.list_depth()), [0, 1, 2, 1])
  assert_eq(deleted.current.selection.focus, { block: "before", offset: 6, })
  assert_eq(deleted.operations(), [RemoveTextBlock("empty")])
}

///|
test "Backspace treats an empty nested item before shallower items as a middle item" {
  let before = Text("before", NestedList(false, 2), [
    { text: "Before", marks: [], },
  ])
  let state = State::new({
    blocks: [
      Text("root", BulletedList, [{ text: "Parent", marks: [], }]),
      Text("branch", NestedList(false, 1), [{ text: "Branch", marks: [], }]),
      before,
      Text("empty", NestedList(false, 2), []),
      Text("next", NestedList(false, 1), [{ text: "Next", marks: [], }]),
      Text("final", BulletedList, []),
    ],
  }).unwrap()
  let leaves = state.snapshot().document.leaves()
  let deleted = state
    .apply(Select(leaves[3].start, leaves[3].start))
    .apply(Backspace)
  assert_eq(deleted.operations(), [RemoveTextBlock("empty")])
  assert_eq(
    deleted.snapshot().document.blocks,
    [
      ..state.snapshot().document.blocks[:3],
      ..state.snapshot().document.blocks[4:],
    ],
  )
  assert_eq(deleted.snapshot().selection.focus, { block: "before", offset: 6, })
  let end = deleted.snapshot().document.leaves().last().unwrap().start
  let converted = deleted.apply(Select(end, end)).apply(Backspace)
  assert_eq(converted.operations(), [SetBlockKind("final", Paragraph)])
  assert_eq(converted.snapshot().selection.focus, { block: "final", offset: 0, })
}

///|
test "multi item indentation is atomic and excludes the selection end boundary" {
  let indented = nested_fixture().apply(Select(6, 20)).apply(IndentList)
  assert_eq(
    indented.current.document.leaves().map(leaf => leaf.kind.list_depth()),
    [0, 1, 1, 0],
  )
  assert_eq(indented.current.selection.anchor.offset, 0)
  assert_eq(indented.current.selection.focus.block, "d")
  let mixed = State::new({
    blocks: [Block::paragraph("a", "One"), Text("b", BulletedList, [])],
  }).unwrap()
  assert_eq(mixed.apply(Select(0, 4)).apply(IndentList).operations, [])
}

///|
test "parent duplication deletion and movement retain whole nested subtrees" {
  let state = nested_fixture().apply(Select(6, 6)).apply(IndentList)
  assert_eq(state.current.document.list_subtree("a"), ["a", "b"])
  let moved = state.apply(MoveBlock("a", "c", true))
  assert_eq(moved.current.document.leaves().map(leaf => leaf.id), [
    "c", "a", "b", "d",
  ])
  assert_eq(state.apply(MoveBlock("a", "b", true)).operations, [])
  let duplicated = state.apply(DuplicateBlock("a"))
  assert_eq(
    duplicated.current.document.plain_text(),
    "Alpha\nBravo\nAlpha\nBravo\nCharlie\nDelta",
  )
  assert_eq(duplicated.current.document.leaves()[2].runs[0].marks, [Bold])
  assert_eq(
    duplicated.current.document.leaves().map(leaf => leaf.kind.list_depth()),
    [0, 1, 0, 1, 0, 0],
  )
  let deleted = state.apply(DeleteBlock("a"))
  assert_eq(deleted.current.document.leaves().map(leaf => leaf.id), ["c", "d"])
  assert_eq(deleted.current.document.validate(), None)
}

///|
test "orphan projection and maximum list depth remain bounded without repair operations" {
  let doc : Document = {
    blocks: [
      Text("a", NestedList(true, 3), []),
      Text("b", NestedList(false, 6), []),
    ],
  }
  assert_eq(
    doc.normalize_lists().leaves().map(leaf => leaf.kind.list_depth()),
    [0, 1],
  )
  assert_true(
    State::new({ blocks: [Text("bad", NestedList(true, 9), [])], }) is Err(_),
  )
  let blocks : Array[Block] = []
  for i in 0..<=8 {
    blocks.push(
      Text(i.to_string(), NumberedList.with_list_depth(i), [
        { text: "x", marks: [], },
      ]),
    )
  }
  blocks.push(Text("last", NestedList(true, 8), []))
  let capped = State::new({ blocks, }).unwrap().apply(Select(18, 18))
  assert_eq(capped.apply(IndentList).operations, [])
  assert_eq(capped.current.document.validate(), None)
}

///|
test "Enter at a parent end inserts the sibling before its existing descendants" {
  let state = nested_fixture().apply(Select(6, 6)).apply(IndentList)
  let next = state.apply(Select(5, 5)).apply(Insert("\n"))
  assert_eq(
    next.current.document.plain_text(),
    "Alpha\n\nBravo\nCharlie\nDelta",
  )
  let sibling = next.current.document.leaves()[1]
  assert_eq(next.current.document.list_subtree("a"), ["a"])
  assert_eq(next.current.document.list_subtree(sibling.id), [sibling.id, "b"])
  assert_eq(sibling.kind, NumberedList)
  assert_eq(next.current.selection.focus, { block: sibling.id, offset: 0, })
}
