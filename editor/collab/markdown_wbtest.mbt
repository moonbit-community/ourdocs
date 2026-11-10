///|
fn markdown_type(session : Session, text : String) -> Unit {
  for ch in text {
    session.dispatch(Insert(ch.to_string()))
  }
}

///|
test "Markdown inline rules preserve shared character identities after moves and rich runs" {
  for source in ["**bold*", "_italic", "`code", "[link](https://example.com"] {
    for moved in [false, true] {
      let a = Session::new(client_id=995UL, initial={
        blocks: [
          Text("a", Paragraph, [
            { text: source, marks: [Italic], },
            { text: " suffix", marks: [Bold], },
          ]),
          @core.Block::paragraph("b", "after"),
        ],
      }).unwrap()
      defer a.destroy()
      if moved {
        a.dispatch(MoveBlock("b", "a", false))
      }
      let doc = a.view().snapshot.document
      let at = doc.offset_of({ block: "a", offset: source.length(), })
      let close = if source.has_prefix("**") {
        "*"
      } else if source.has_prefix("_") {
        "_"
      } else if source.has_prefix("`") {
        "`"
      } else {
        ")"
      }
      let expected = @core.State::new(doc, prefix="995")
        .unwrap()
        .apply(InputText(at, at, close))
        .snapshot().document
      a.dispatch(InputText(at, at, close))
      assert_eq(a.view().snapshot.document, expected)
      assert_eq(expected.validate(), None)
      assert_true(
        expected.leaves().iter().find_first(leaf => leaf.id == "a").unwrap().runs
        .last()
        .unwrap().marks.contains(Bold),
      )
      a.dispatch(Undo)
      assert_true(
        a.view().snapshot.document
        .leaves()
        .iter()
        .find_first(leaf => leaf.id == "a")
        .unwrap().text.contains(source + close),
      )
    }
  }
}

///|
test "Markdown conversions have source-preserving one-step undo and stable redo" {
  for
    source in [
      "# ", "## ", "> ", "- ", "--- ", "```js\n", "**bold**", "_emphasis_", "`中文😀`",
      "[link](https://example.com)",
    ] {
    for moved in [false, true] {
      let a = Session::new(client_id=991UL, initial={
        blocks: [
          @core.Block::paragraph("a", ""),
          @core.Block::paragraph("b", "after"),
        ],
      }).unwrap()
      defer a.destroy()
      if moved {
        a.dispatch(MoveBlock("b", "a", false))
      }
      let at = a.view().snapshot.document.offset_of({ block: "a", offset: 0, })
      a.dispatch(Select(at, at))
      markdown_type(a, source)
      let converted = a.view().snapshot.document
      assert_eq(converted.validate(), None)
      let b = Session::join(client_id=992UL, a.export_update()).unwrap()
      defer b.destroy()
      a.dispatch(Undo)
      exchange(a, b)
      let raw = a.view().snapshot.document
      assert_eq(
        raw.leaves().iter().find_first(leaf => leaf.id == "a").unwrap().kind,
        Paragraph,
      )
      assert_true(raw.plain_text().contains(source))
      a.dispatch(Redo)
      exchange(a, b)
      assert_eq(a.view().snapshot.document, converted)
    }
  }
}

///|
test "Markdown conversion and local undo retain concurrent remote text" {
  let a = Session::new(client_id=993UL, initial={
    blocks: [@core.Block::paragraph("a", "**bold*")],
  }).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=994UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch_group([Select(7, 7)])
  a.dispatch(InputText(7, 7, "*"))
  b.dispatch_group([Select(0, 0), Insert("remote ")])
  exchange(a, b)
  assert_eq(a.view().snapshot.document.plain_text(), "remote bold")
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document.plain_text(), "remote **bold**")
}
