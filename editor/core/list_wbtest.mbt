///|
test "list splits and multiline replacements retain kind identity marks and quote ancestry" {
  for kind in [BulletedList, NumberedList] {
    let initial : Document = {
      blocks: [
        Quote("quote", [
          Text("item", kind, [{ text: "Alpha beta", marks: [Bold], }]),
        ]),
      ],
    }
    let state = State::new(initial)
      .unwrap()
      .apply(Select(5, 5))
      .apply(Insert("\n"))
    let doc = state.current.document
    assert_eq(doc.plain_text(), "Alpha\n beta")
    assert_eq(doc.leaves().map(leaf => leaf.kind), [kind, kind])
    assert_eq(doc.leaves()[0].id, "item")
    assert_eq(doc.leaves()[1].runs[0].marks, [Bold])
    assert_eq(doc.quote_paths()[doc.leaves()[1].id], ["quote"])
    assert_eq(doc.validate(), None)
    let pasted = state.apply(
      Replace(0, doc.plain_text().length(), "One\nTwo\nThree"),
    )
    assert_eq(pasted.current.document.leaves().map(leaf => leaf.kind), [
      kind, kind, kind,
    ])
    assert_eq(pasted.current.document.leaves()[0].id, "item")
  }
}

///|
test "empty list Enter exits the list before its surrounding quote" {
  for kind in [BulletedList, NumberedList] {
    let state = State::new({
      blocks: [Quote("quote", [Text("item", kind, [])])],
    }).unwrap()
    let exited = state.apply(Insert("\n"))
    assert_eq(exited.current.document.blocks, [
      Quote("quote", [Text("item", Paragraph, [])]),
    ])
    assert_eq(exited.operations, [SetBlockKind("item", Paragraph)])
    assert_eq(exited.current.selection, state.current.selection)
    assert_eq(exited.apply(Insert("\n")).current.document.blocks, [
      Text("item", Paragraph, []),
    ])
  }
}

///|
test "Backspace at a list start removes its marker without merging or deleting text" {
  let initial : Document = {
    blocks: [
      Text("a", BulletedList, [{ text: "One", marks: [Italic], }]),
      Text("b", BulletedList, [{ text: "Two", marks: [], }]),
    ],
  }
  let state = State::new(initial).unwrap()
  let first = state.apply(Backspace)
  assert_eq(first.current.document.leaves()[0].kind, Paragraph)
  assert_eq(first.current.document.plain_text(), "One\nTwo")
  let second = state.apply(Select(4, 4)).apply(Backspace)
  assert_eq(second.current.document.leaves().map(leaf => leaf.id), ["a", "b"])
  assert_eq(second.current.document.leaves().map(leaf => leaf.kind), [
    BulletedList,
    Paragraph,
  ])
  assert_eq(second.current.document.plain_text(), "One\nTwo")
  let joined = state.apply(Select(3, 3)).apply(DeleteForward)
  assert_eq(joined.current.document.plain_text(), "OneTwo")
  assert_eq(joined.current.document.leaves()[0].kind, BulletedList)
  assert_eq(joined.current.document.leaves()[0].runs[0].marks, [Italic])
  assert_eq(
    state.apply(SetReadOnly(true)).apply(Backspace).current.document,
    initial,
  )
}

///|
test "list conversion respects selection boundaries and preserves rich block identities" {
  let state = make().apply(Select(0, 12)).apply(SetKind(NumberedList))
  assert_eq(state.current.document.leaves().map(leaf => leaf.kind), [
    NumberedList,
    NumberedList,
    Paragraph,
  ])
  assert_eq(state.current.document.leaves().map(leaf => leaf.id), [
    "a", "b", "c",
  ])
  assert_eq(state.current.document.leaves()[1].runs[0].marks, [Bold])
  assert_eq(state.current.document.quote_paths()["b"], ["q"])
  assert_eq(state.current.document.validate(), None)
}
