///|
fn formatting_state() -> State {
  State::new({
    blocks: [Block::paragraph("a", "Alpha"), Block::paragraph("b", "Beta")],
  }).unwrap()
}

///|
test "underline and independent colors format reversed cross-block selections" {
  let state = formatting_state()
    .apply(Select(9, 1))
    .apply(ToggleMark(Underline))
    .apply(SetForeground(Some(Blue)))
    .apply(SetBackground(Some(LightYellow)))
  assert_eq(state.current.document.plain_text(), "Alpha\nBeta")
  assert_eq(state.current.selection.anchor, { block: "b", offset: 3, })
  assert_eq(state.current.selection.focus, { block: "a", offset: 1, })
  assert_eq(state.current.selection_marks(), [
    Underline,
    Foreground(Blue),
    Background(LightYellow),
  ])
  let next = state
    .apply(SetForeground(Some(Red)))
    .apply(SetForeground(Some(Red)))
    .apply(SetBackground(None))
  assert_eq(next.current.selection_marks(), [Underline, Foreground(Red)])
  assert_eq(
    next.apply(SetForeground(None)).apply(ToggleMark(Underline)).current.document,
    formatting_state().current.document,
  )
}

///|
test "colors are idempotent typing attributes and reject unsafe values" {
  let state = formatting_state()
    .apply(Select(2, 2))
    .apply(SetForeground(Some(Blue)))
    .apply(SetForeground(Some(Blue)))
    .apply(SetBackground(Some(LightYellow)))
    .apply(ToggleMark(Underline))
  assert_eq(TextColor::from_key("red;display:none"), None)
  assert_eq(state.apply(Insert("😀")).current.document.leaves()[0].runs[1], {
    text: "😀",
    marks: [Underline, Foreground(Blue), Background(LightYellow)],
  })
  assert_eq(BackgroundColor::from_key("url(x)"), None)
  let code = state.apply(SetKind(CodeBlock("moonbit")))
  assert_eq(code.apply(SetForeground(Some(Red))).current, code.current)
}

///|
test "strikethrough toggles across a selection and reports common formatting" {
  let formatted = formatting_state()
    .apply(Select(0, 5))
    .apply(ToggleMark(Strikethrough))
  assert_eq(formatted.current.document.leaves()[0].runs[0].marks, [
    Strikethrough,
  ])
  assert_eq(formatted.current.selection_marks(), [Strikethrough])
  assert_eq(
    formatted.apply(ToggleMark(Strikethrough)).current.document,
    formatting_state().current.document,
  )
}

///|
test "mixed selections expose only common formatting and clipboard retains colors" {
  let state = formatting_state()
    .apply(Select(0, 3))
    .apply(ToggleMark(Underline))
    .apply(SetForeground(Some(Blue)))
    .apply(SetBackground(Some(LightYellow)))
  assert_eq(state.apply(Select(0, 5)).current.selection_marks(), [])
  let fragment = state.current.fragment().unwrap()
  assert_true(fragment.html().contains("<u>"))
  assert_true(fragment.html().contains("color:#245bdb"))
  assert_true(
    fragment.html().contains("background-color:rgba(255,246,122,0.8)"),
  )
  assert_eq(fragment.plain_text(), "Alp")
  assert_eq(
    formatting_state().apply(Select(0, 5)).apply(PasteFragment(fragment)).current.document.leaves()[0].runs[0].marks,
    [Underline, Foreground(Blue), Background(LightYellow)],
  )
}
