///|
test "a mention across formatted runs has exactly two caret positions" {
  let mention = Mention::{
    id: "00112233445566778899aabbccddeeff",
    user_id: "charlie",
    name: "Charlie Zhou",
  }
  let state = State::new({
    blocks: [
      Text("p", Paragraph, [
        { text: "before ", marks: [], },
        { text: "@Charlie ", marks: [Mention(mention), Bold], },
        { text: "Zhou", marks: [Mention(mention)], },
        { text: " after", marks: [], },
      ]),
    ],
  }).unwrap()
  for (at, expected) in [(8, 7), (19, 20)] {
    let selection = state.apply(Select(at, at)).snapshot().selection
    assert_eq(selection.anchor.offset, expected)
    assert_eq(selection.focus.offset, expected)
  }
  let backward = state.apply(Select(19, 9)).snapshot().selection
  assert_eq(backward.anchor.offset, 20)
  assert_eq(backward.focus.offset, 7)
  for command in [Backspace, DeleteForward] {
    let edge = if command == Backspace { 20 } else { 7 }
    let edited = state.apply(Select(edge, edge)).apply(command).snapshot().document
    assert_eq(edited.plain_text(), "before  after")
    assert_true(edited.mentions().is_empty())
  }
  let mobile = state.apply(InputText(10, 11, "新")).snapshot().document
  assert_eq(mobile.plain_text(), "before 新 after")
  assert_true(mobile.mentions().is_empty())
  let outside = state.apply(Replace(19, 19, "!")).snapshot().document
  assert_eq(outside.plain_text(), "before @Charlie Zhou! after")
  assert_eq(outside.mentions(), [mention])
}
