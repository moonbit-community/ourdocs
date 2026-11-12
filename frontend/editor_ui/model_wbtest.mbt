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
test "selection context and conversion capabilities distinguish prose source and objects" {
  let document : @core.Document = {
    blocks: [
      @core.Block::paragraph("p", "Text"),
      Text("c", CodeBlock("moonbit"), [{ text: "code", marks: [], }]),
      Text("d", Divider, []),
    ],
  }
  let state = @core.State::new(document).unwrap()
  assert_true(selection_context(state.snapshot()) is Caret)
  assert_true(
    selection_context(state.apply(Select(0, 4)).snapshot()) is RichText,
  )
  assert_true(
    selection_context(state.apply(Select(5, 9)).snapshot()) is SourceText,
  )
  assert_true(
    selection_context(state.apply(Select(10, 11)).snapshot()) is Objects,
  )
  assert_true(selection_context(state.apply(Select(0, 11)).snapshot()) is Mixed)
}

///|
test "the primary color action clears existing backgrounds and fills mixed selections" {
  let document : @core.Document = {
    blocks: [
      Text("a", Paragraph, [
        {
          text: "Colored",
          marks: [Underline, Foreground(Blue), Background(Green)],
        },
        { text: " plain", marks: [], },
      ]),
    ],
  }
  let initial = @core.State::new(document).unwrap()
  let choice : ColorChoice = Highlight(default_highlight_color)
  let selected = initial.apply(Select(0, 7))
  let cleared = selected.apply(choice.command(selected.snapshot()))
  assert_eq(cleared.snapshot().document.leaves()[0].runs[0].marks, [
    Underline,
    Foreground(Blue),
  ])
  let mixed = initial.apply(Select(13, 0))
  let filled = mixed.apply(choice.command(mixed.snapshot()))
  assert_eq(
    mark_color(filled.snapshot().selection_marks(), true),
    Some(default_highlight_color.key()),
  )
  assert_eq(filled.snapshot().selection, mixed.snapshot().selection)
}

///|
test "slash commands activate only in a collapsed block prefix" {
  assert_true(slash_state(menu_snapshot("/h2", 3)) is Slash("one", "h2", 0, 3))
  assert_true(slash_state(menu_snapshot("a/b", 3)) is Closed)
  assert_true(slash_state(menu_snapshot("/hello world", 12)) is Closed)
  assert_eq(block_choices("en", query="h2").length(), 1)
  assert_eq(block_choices("zh", query="二级").length(), 1)
  assert_eq(block_choices("en", query="bullet")[0].id, "bulleted-list")
  assert_eq(block_choices("zh", query="有序")[0].id, "numbered-list")
  assert_eq(block_choices("en", query="divider")[0].id, "divider")
  assert_eq(block_choices("zh", query="分割")[0].id, "divider")
  assert_true(block_choices("en", query="missing command").is_empty())
}

///|
test "list type commands reuse the existing block identity" {
  let snapshot = menu_snapshot("Alpha", 2)
  assert_eq(type_commands(snapshot, "one", "bulleted-list"), [
    @core.Select(0, 0),
    @core.SetKind(BulletedList),
  ])
  assert_eq(type_commands(snapshot, "one", "numbered-list"), [
    @core.Select(0, 0),
    @core.SetKind(NumberedList),
  ])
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
fn test_chrome(
  surface~ : Surface = Closed,
  hovered~ : String = "",
  focused~ : Bool = true,
) -> Chrome {
  {
    surface,
    hovered,
    focused,
    selected: 0,
    address: "",
    invalid: false,
    dismissed: "",
    last_color: Highlight(default_highlight_color),
  }
}

///|
test "focused and hovered handles remain independent and use semantic block types" {
  let document : @core.Document = {
    blocks: [
      Text("h", Heading(1), [{ text: "Title", marks: [], }]),
      @core.Block::paragraph("p", "Prose"),
      Text("d", Divider, []),
    ],
  }
  let state = @core.State::new(document).unwrap()
  assert_eq(rail_blocks(test_chrome(hovered="p"), state.snapshot()), ["h", "p"])
  assert_eq(rail_blocks(test_chrome(focused=false), state.snapshot()), [])
  assert_eq(rail_blocks(test_chrome(hovered="h"), state.snapshot()), ["h"])
  assert_eq(rail_blocks(test_chrome(), state.apply(Select(0, 5)).snapshot()), [])
  assert_eq(
    rail_blocks(test_chrome(), state.apply(Select(12, 13)).snapshot()),
    ["d"],
  )
  assert_eq(
    rail_blocks(
      test_chrome(surface=BlockMenu("p"), focused=false),
      state.snapshot(),
    ),
    ["p"],
  )
  assert_eq(block_type(state.snapshot(), document.leaves()[0]), "heading1")
}
