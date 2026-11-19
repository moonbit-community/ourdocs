///|
fn todo_fixture() -> State {
  State::new({
    blocks: [
      Text("a", Todo(false, 0), [{ text: "First", marks: [Bold], }]),
      Text("b", Todo(true, 1), [{ text: "Child", marks: [], }]),
      Block::paragraph("c", "After"),
    ],
  }).unwrap()
}

///|
test "dropping a paragraph after a completed task preserves both block types" {
  let state = State::new({
    blocks: [
      Block::paragraph("body", "After"),
      Text("task", Todo(true, 0), [{ text: "Task", marks: [], }]),
    ],
  }).unwrap()
  let moved = state.apply(MoveBlockTo("body", After("task")))
  assert_eq(moved.snapshot().document.leaves().map(leaf => leaf.kind), [
    Todo(true, 0),
    Paragraph,
  ])
  assert_eq(moved.snapshot().document.validate(), None)
}

///|
test "todo completion preserves text selection depth and descendants" {
  let before = todo_fixture().apply(Select(2, 4))
  let next = before.apply(SetTodoChecked("a", true))
  assert_eq(next.current.document.leaves()[0].kind, Todo(true, 0))
  assert_eq(
    next.current.document.leaves()[0].runs,
    before.current.document.leaves()[0].runs,
  )
  assert_eq(next.current.selection, before.current.selection)
  assert_eq(next.current.document.leaves()[1].kind, Todo(true, 1))
  assert_eq(next.operations, [SetTodoChecked("a", true)])
  assert_eq(next.apply(SetTodoChecked("a", true)).operations, [])
  assert_eq(next.apply(SetTodoChecked("c", true)).operations, [])
  assert_eq(
    before.apply(SetReadOnly(true)).apply(SetTodoChecked("a", true)).current,
    before.current,
  )
  assert_eq(
    before.apply(BeginComposition).apply(SetTodoChecked("a", true)).current,
    before.current,
  )
}

///|
test "todo is one list family across completion and nesting" {
  assert_true(Todo(true, 2).is_list())
  assert_eq(Todo(true, 2).list_family(), Todo(false, 0))
  assert_eq(Todo(true, 2).with_list_depth(3), Todo(true, 3))
  let state = todo_fixture()
  assert_eq(state.current.document.list_subtree("a"), ["a", "b"])
  let outdent = state.apply(Select(6, 6)).apply(OutdentList)
  assert_eq(outdent.current.document.leaves()[1].kind, Todo(true, 0))
  let indent = outdent.apply(IndentList)
  assert_eq(indent.current.document.leaves()[1].kind, Todo(true, 1))
  assert_eq(indent.current.document.validate(), None)
}

///|
test "todo Enter retains completion only on the original item" {
  let state = State::new({
    blocks: [
      Text("a", Todo(true, 0), [{ text: "Task body", marks: [Italic], }]),
    ],
  }).unwrap()
  let split = state.apply(Select(4, 4)).apply(Insert("\n"))
  assert_eq(split.current.document.leaves().map(leaf => leaf.kind), [
    Todo(true, 0),
    Todo(false, 0),
  ])
  assert_eq(split.current.document.plain_text(), "Task\n body")
  let exited = State::new({ blocks: [Text("a", Todo(true, 0), [])], })
    .unwrap()
    .apply(Insert("\n"))
  assert_eq(exited.current.document.leaves()[0].kind, Paragraph)
  let stepped = state.apply(Backspace)
  assert_eq(stepped.current.document.leaves()[0].kind, Paragraph)
  assert_eq(stepped.current.document.plain_text(), "Task body")
  let parent = todo_fixture()
    .apply(SetTodoChecked("a", true))
    .apply(Select(5, 5))
    .apply(Insert("\n"))
  assert_eq(parent.current.document.leaves().map(leaf => leaf.kind), [
    Todo(true, 0),
    Todo(true, 1),
    Todo(false, 0),
    Paragraph,
  ])
}

///|
test "todo Markdown supports only hyphen task prefixes and their list continuation" {
  for (prefix, checked) in [("- [ ]", false), ("- [x]", true)] {
    let next = type_markdown(prefix + " " + "Task").snapshot()
    assert_eq(next.document.leaves()[0].kind, Todo(checked, 0))
    assert_eq(next.document.plain_text(), "Task")
  }
  for literal in ["[] ", "[ ] ", "[x] ", "- [X] ", "- [] ", "* [ ] ", "+ [x] "] {
    assert_false(
      type_markdown(literal).snapshot().document.leaves()[0].kind is Todo(_, _),
    )
  }
  let pasted = State::new(Document::empty())
    .unwrap()
    .apply(PasteText("- [x] Task"))
  assert_eq(pasted.current.document.leaves()[0].kind, Paragraph)
  let code = State::new({ blocks: [Text("code", CodeBlock("text"), [])], }).unwrap()
  assert_eq(
    type_markdown("- [x] ", state=code).snapshot().document.leaves()[0].kind,
    CodeBlock("text"),
  )
}

///|
test "todo conversion clipboard and moves share existing list structure" {
  let state = todo_fixture()
  let converted = state.apply(Select(6, 6)).apply(SetKind(NumberedList))
  assert_eq(converted.current.document.leaves()[1].kind, NestedList(true, 1))
  let restored = converted.apply(SetKind(Todo(false, 0)))
  assert_eq(restored.current.document.leaves()[1].kind, Todo(false, 1))
  let moved = state.apply(MoveBlockTo("a", After("c")))
  assert_eq(moved.current.document.leaves().map(leaf => leaf.id), [
    "c", "a", "b",
  ])
  let fragment : Fragment = {
    version: 1,
    blocks: state.current.document.blocks,
    open_start: false,
    open_end: false,
  }
  assert_true(fragment.validate())
  assert_true(fragment.html().contains("data-ourdocs-todo=\"true\""))
  assert_true(fragment.html().contains("disabled checked"))
  assert_true(fragment.html().contains("<strong>First</strong>"))
}

///|
test "task Markdown does not reinterpret a preexisting bullet item" {
  let state = State::new({ blocks: [Text("a", BulletedList, [])], }).unwrap()
  assert_eq(
    type_markdown("[ ] ", state~).snapshot().document.leaves()[0].kind,
    BulletedList,
  )
  let started = type_markdown("- ")
  let edited = type_markdown(
    "[ ] ",
    state=started.apply(SetKind(Paragraph)).apply(SetKind(BulletedList)),
  )
  assert_eq(edited.snapshot().document.leaves()[0].kind, BulletedList)
  let fragment : Fragment = {
    version: 1,
    blocks: [
      Text("a", Todo(false, 0), [{ text: "One", marks: [], }]),
      Text("b", Todo(true, 0), [{ text: "Two", marks: [], }]),
    ],
    open_start: false,
    open_end: false,
  }
  assert_eq(fragment.plain_text(), "- [ ] One\n- [x] Two")
}

///|
test "todo review cancels a typed task prefix when the caret interrupts it" {
  let prefix = type_markdown("- ")
  let edited = type_markdown("long body", state=prefix)
  let interrupted = type_markdown("[x] ", state=edited.apply(Select(0, 0)))
  assert_eq(interrupted.snapshot().document.leaves()[0].kind, BulletedList)
  let partial = type_markdown("- [")
  let moved = partial.apply(Select(0, 0)).apply(Select(1, 1))
  assert_eq(
    type_markdown("x] ", state=moved).snapshot().document.leaves()[0].kind,
    BulletedList,
  )
}

///|
test "todo review does not revive an interrupted prefix through history or focus" {
  let prefix = type_markdown("- ")
  assert_eq(
    type_markdown("[x] ", state=prefix.end_input_sequence()).snapshot().document.leaves()[0].kind,
    BulletedList,
  )
}
