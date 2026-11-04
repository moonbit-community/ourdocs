///|
fn menu_snapshot(text : String, offset : Int32) -> @core.Snapshot {
  let doc : @core.Document = {
    blocks: [Text("one", Paragraph, [{ text, marks: [], }])],
  }
  {
    document: doc,
    selection: { anchor: doc.point_at(offset), focus: doc.point_at(offset), },
    marks: [],
  }
}

///|
test "slash commands activate only in a collapsed block prefix" {
  assert_true(slash_state(menu_snapshot("/h2", 3)) is Slash("one", "h2", 0, 3))
  assert_true(slash_state(menu_snapshot("a/b", 3)) is Closed)
  assert_true(slash_state(menu_snapshot("/hello world", 12)) is Closed)
  assert_eq(block_choices("en", query="h2").length(), 1)
  assert_eq(block_choices("zh", query="二级").length(), 1)
  assert_true(block_choices("en", query="missing command").is_empty())
}

///|
test "link editing expands a collapsed cursor to its marked text range" {
  let doc : @core.Document = {
    blocks: [
      Text("link", Paragraph, [
        { text: "Before ", marks: [], },
        { text: "li", marks: [Link("https://example.com")], },
        { text: "nk", marks: [Bold, Link("https://example.com")], },
        { text: " after", marks: [], },
      ]),
    ],
  }
  let snapshot : @core.Snapshot = {
    document: doc,
    selection: { anchor: doc.point_at(9), focus: doc.point_at(9), },
    marks: [Link("https://example.com")],
  }
  assert_eq(link_range(snapshot), (7, 11))
}

///|
test "viewport geometry decodes an object and treats missing geometry as unavailable" {
  let bounds = decode_bounds(
    "{\"left\":120,\"top\":300,\"right\":240,\"bottom\":325}",
  ).unwrap()
  assert_eq(bounds.left, 120.0)
  assert_eq(bounds.bottom, 325.0)
  assert_true(decode_bounds("null") is None)
}
