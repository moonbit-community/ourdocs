///|
test "inline capabilities follow the complete half-open selection" {
  let document : Document = {
    blocks: [
      Block::paragraph("p", "Text"),
      Text("c", CodeBlock("text"), [{ text: "code", marks: [], }]),
      Text("d", Divider, []),
      Block::paragraph("after", "End"),
    ],
  }
  let state = State::new(document).unwrap()
  assert_true(state.apply(Select(0, 4)).snapshot().supports_inline_formatting())
  assert_false(
    state.apply(Select(0, 6)).snapshot().supports_inline_formatting(),
  )
  assert_false(
    state.apply(Select(5, 9)).snapshot().supports_inline_formatting(),
  )
  let after = state.apply(Select(12, 15))
  assert_eq(after.snapshot().selected_leaves().map(leaf => leaf.id), ["after"])
  assert_true(after.snapshot().supports_inline_formatting())
  assert_eq(
    after.apply(ToggleMark(Bold)).snapshot().document.leaves().last().unwrap().runs[0].marks,
    [Bold],
  )
}
