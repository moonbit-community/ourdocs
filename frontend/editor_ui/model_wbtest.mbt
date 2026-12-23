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
  assert_eq(block_choices("en", query="math")[0].id, "math-block")
  assert_eq(block_choices("zh", query="公式块")[0].id, "math-block")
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
test "formula block actions open a source editor instead of inserting a default" {
  let snapshot = menu_snapshot("/math", 5)
  assert_eq(type_commands(snapshot, "one", "math-block"), [])
}

///|
test "todo choices and conversion use shared list capabilities" {
  assert_eq(block_choices("en", query="checklist")[0].id, "todo-list")
  assert_eq(block_choices("zh", query="待办")[0].id, "todo-list")
  let snapshot = menu_snapshot("Task", 2)
  assert_eq(type_commands(snapshot, "one", "todo-list"), [
    @core.Select(0, 0),
    SetKind(Todo(false, 0)),
  ])
  let document : @core.Document = {
    blocks: [
      Text("parent", Todo(false, 0), []),
      Text("task", Todo(true, 1), [{ text: "Done", marks: [], }]),
    ],
  }
  let snapshot = @core.State::new(document).unwrap().snapshot()
  assert_eq(block_type(snapshot, document.leaves()[1]), "todo-list")
  assert_false(
    conversion_ids(snapshot, document.leaves()[1]).contains("todo-list"),
  )
  assert_true(node_action_ids(snapshot, "task").contains("outdent-list"))
  assert_true(node_action_ids(snapshot, "task").contains("insert-before"))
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
  assert_eq(selected_links(snapshot), [(7, 11, "https://example.com")])
  assert_eq(
    hovered_link_range(snapshot, "link", 9, "https://example.com"),
    Some((7, 11)),
  )
  assert_eq(
    selected_links({
      ..snapshot,
      selection: { anchor: doc.point_at(15), focus: doc.point_at(8), },
    }),
    [(7, 11, "https://example.com")],
  )
  assert_true(
    selected_links({
      ..snapshot,
      selection: { anchor: doc.point_at(0), focus: doc.point_at(7), },
    }).is_empty(),
  )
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
    keyboard_open: false,
    rail: "",
    rail_retiring: 0,
    clipboard_busy: false,
    clipboard_error: false,
    menu: @menu.State::new(),
    menu_pointer: false,
    address: "",
    inline_text: "",
    emoji_category: 0,
    date_value: "",
    time_value: "",
    due_zone: "",
    invalid: false,
    dismissed: "",
    last_color: Highlight(default_highlight_color),
  }
}

///|
test "one handle follows hover and pins an open menu without following caret selection" {
  let document : @core.Document = {
    blocks: [
      Text("h", Heading(1), [{ text: "Title", marks: [], }]),
      @core.Block::paragraph("p", "Prose"),
      Text("d", Divider, []),
    ],
  }
  let state = @core.State::new(document).unwrap()
  assert_eq(rail_blocks(test_chrome(hovered="p"), state.snapshot()), ["p"])
  assert_eq(rail_blocks(test_chrome(focused=false), state.snapshot()), [])
  assert_eq(rail_blocks(test_chrome(hovered="h"), state.snapshot()), ["h"])
  assert_eq(rail_blocks(test_chrome(), state.apply(Select(0, 5)).snapshot()), [])
  assert_eq(
    rail_blocks(test_chrome(), state.apply(Select(12, 13)).snapshot()),
    [],
  )
  assert_eq(
    rail_blocks(
      test_chrome(surface=BlockMenu("p"), focused=false),
      state.snapshot(),
    ),
    ["p"],
  )
  assert_eq(
    rail_blocks(
      test_chrome(surface=BlockMenu("h"), hovered="p"),
      state.snapshot(),
    ),
    ["h"],
  )
  assert_eq(rail_blocks(test_chrome(hovered="deleted"), state.snapshot()), [])
  assert_eq(block_type(state.snapshot(), document.leaves()[0]), "heading1")
}

///|
test "block action plans and conversions reflect structural capabilities" {
  let document : @core.Document = {
    blocks: [
      Text("h", Heading(1), [{ text: "Title", marks: [], }]),
      Text("c", CodeBlock("text"), [{ text: "source", marks: [], }]),
      Text("d", Divider, []),
      Text("l", BulletedList, [{ text: "item", marks: [], }]),
    ],
  }
  let snapshot = @core.State::new(document).unwrap().snapshot()
  let leaves = document.leaves()
  assert_false(node_action_ids(snapshot, leaves[0].id).contains("move-up"))
  assert_false(node_action_ids(snapshot, leaves[3].id).contains("move-down"))
  assert_false(node_action_ids(snapshot, leaves[2].id).contains("turn"))
  assert_false(node_action_ids(snapshot, leaves[1].id).contains("indent-list"))
  assert_true(node_action_ids(snapshot, leaves[3].id).contains("outdent-list"))
  assert_false(conversion_ids(snapshot, leaves[0]).contains("heading1"))
  assert_false(conversion_ids(snapshot, leaves[0]).contains("image"))
  assert_false(conversion_ids(snapshot, leaves[0]).contains("divider"))
  assert_true(conversion_ids(snapshot, leaves[1]).contains("paragraph"))
  assert_true(conversion_ids(snapshot, leaves[2]).is_empty())
  assert_eq(
    menu_items(test_chrome(surface=BlockMenu("d")), "en", snapshot).map(item => {
      item.id
    }),
    ["move-up", "move-down", "insert-before", "insert", "duplicate", "delete"],
  )
  assert_true(
    command_tree(test_chrome(surface=BlockMenu("d")), "en", snapshot).all(item => {
      item.id != "turn"
    }),
  )
  let quote = @core.State::new(document).unwrap()
  let commands = type_commands(snapshot, "h", "quote")
  let converted = commands.fold(init=quote, (state, command) => {
    state.apply(command)
  })
  assert_eq(
    block_type(converted.snapshot(), converted.snapshot().document.leaves()[0]),
    "heading1",
  )
  assert_false(converted.snapshot().document.quote_paths()["h"].is_empty())
}

///|
test "table block menu offers structural commands without a floating table rail" {
  let initial = @core.State::new(@core.Document::empty())
    .unwrap()
    .apply(InsertTable("b0", true))
  let snapshot = initial.snapshot()
  let table = snapshot.document.blocks[0].id()
  assert_eq(rail_blocks(test_chrome(hovered=table), snapshot), [])
  let items = command_tree(
    test_chrome(surface=BlockMenu(table)),
    "en",
    snapshot,
  )
  assert_true(
    items.any(item => {
      item.id == "insert-before" &&
      item.default_action == Some("insert-before:paragraph")
    }),
  )
  let commands = block_action_commands(
    snapshot, table, "insert-before:paragraph",
  ).unwrap()
  let next = commands.fold(init=initial, (state, command) => {
    state.apply(command)
  })
  assert_true(next.snapshot().document.blocks[0] is Text(_, Paragraph, _))
  assert_eq(next.snapshot().document.blocks[1].id(), table)
  assert_eq(
    block_action_commands(snapshot, table, "delete"),
    Some([DeleteBlock(table)]),
  )
}

///|
test "handle presence gives fading time without duplicating nodes and cancels on return" {
  let snapshot = menu_snapshot("Text", 0)
  let shown = rail_presence(test_chrome(hovered="one"), snapshot, false)
  assert_eq(shown.rail, "one")
  let leaving = rail_presence({ ..shown, hovered: "", }, snapshot, false)
  assert_eq(leaving.rail_retiring, 6)
  let progress = rail_presence(leaving, snapshot, true)
  assert_eq(progress.rail_retiring, 5)
  assert_true(rail_presence(progress, snapshot, false) == progress)
  let returned = rail_presence({ ..progress, hovered: "one", }, snapshot, false)
  assert_eq(returned.rail_retiring, 0)
  assert_eq(returned.rail, "one")
  let mut retired = leaving
  for _ in 0..<6 {
    retired = rail_presence(retired, snapshot, true)
  }
  assert_eq(retired.rail, "")
}

///|
test "selection controls retire handles immediately and discard the stale hover target" {
  let snapshot = menu_snapshot("Text", 0)
  let shown = rail_presence(test_chrome(hovered="one"), snapshot, false)
  for
    surface in [
      Selection,
      ColorEditor(b"anchor", b"focus"),
      LinkEditor(b"anchor", b"focus", None),
    ] {
    let selecting = { ..shown, surface, rail_retiring: 3, }
    assert_eq(rail_blocks(selecting, snapshot), [])
    let hidden = rail_presence(selecting, snapshot, false)
    assert_eq(hidden.rail, "")
    assert_eq(hidden.hovered, "")
    assert_eq(hidden.rail_retiring, 0)
    let dismissed = rail_presence(
      { ..hidden, surface: Closed, },
      snapshot,
      true,
    )
    assert_eq(dismissed.rail, "")
    let hovered = rail_presence(
      { ..dismissed, hovered: "one", },
      snapshot,
      false,
    )
    assert_eq(hovered.rail, "one")
  }
  let menu = rail_presence(
    { ..shown, surface: BlockMenu("one"), },
    snapshot,
    false,
  )
  assert_eq(menu.rail, "one")
}

///|
test "child type conversion preserves its quote and container actions unwrap explicitly" {
  for kind in [@core.Heading(1), @core.BulletedList] {
    let doc : @core.Document = {
      blocks: [Quote("q", [Text("a", kind, [{ text: "Keep", marks: [], }])])],
    }
    let state = @core.State::new(doc).unwrap()
    let leaf = doc.leaves()[0]
    let id = if kind is Heading(_) { "heading1" } else { "bulleted-list" }
    assert_false(conversion_ids(state.snapshot(), leaf).contains(id))
    let next = type_commands(state.snapshot(), "a", id).fold(init=state, (
      state,
      command,
    ) => state.apply(command))
    assert_eq(next.snapshot().document.quote_paths()["a"], ["q"])
    let actions = menu_items(
      test_chrome(surface=BlockMenu("q")),
      "en",
      state.snapshot(),
    ).map(item => item.id)
    assert_true(actions.contains("unwrap"))
    assert_false(actions.contains("turn"))
    assert_eq(state.apply(UnwrapContainer("q")).snapshot().document.blocks, [
      Text("a", kind, [{ text: "Keep", marks: [], }]),
    ])
    assert_eq(next.snapshot().document.leaves()[0].kind, kind)
    assert_eq(next.snapshot().document.leaves()[0].text, "Keep")
  }
}

///|
test "object toolbar actions use the selected identity and retain empty containers" {
  let document : @core.Document = {
    blocks: [
      @core.Block::paragraph("outside", "Keep"),
      Quote("quote", [Text("divider", Divider, [])]),
    ],
  }
  let initial = @core.State::new(document).unwrap()
  let selected = initial.apply(Select(5, 6)).snapshot()
  assert_eq(selected_object_block(selected), Some("divider"))
  let removed = initial
    .apply(Select(5, 6))
    .apply(selection_delete_command(selected).unwrap())
  assert_eq(removed.snapshot().document.blocks[0], document.blocks[0])
  match removed.snapshot().document.blocks[1] {
    Quote("quote", [Text(_, Paragraph, [])]) => ()
    _ => fail("Deleting the sole object must preserve its container")
  }
  let multiple : @core.Document = {
    blocks: [Text("a", Divider, []), Text("b", Divider, [])],
  }
  let selection = @core.State::new(multiple)
    .unwrap()
    .apply(Select(0, 3))
    .snapshot()
  assert_eq(selected_object_block(selection), None)
  assert_eq(selection_delete_command(selection), Some(Backspace))
  let prose = menu_snapshot("Text", 0)
  assert_eq(selection_delete_command(prose), None)
}

///|
test "only a complete selection of a sole code block can delete it from the toolbar" {
  let code : @core.Block = Text("code", CodeBlock("moonbit"), [
    { text: "let x = 1", marks: [], },
  ])
  let state = @core.State::new({ blocks: [code], }).unwrap()
  for (anchor, focus) in [(0, 9), (9, 0)] {
    let snapshot = state.apply(Select(anchor, focus)).snapshot()
    assert_eq(selection_delete_command(snapshot), Some(DeleteBlock("code")))
    assert_eq(selected_object_block(snapshot), None)
  }
  for (anchor, focus) in [(0, 8), (1, 9), (0, 0)] {
    assert_eq(
      selection_delete_command(state.apply(Select(anchor, focus)).snapshot()),
      None,
    )
  }
  let mixed = @core.State::new({
    blocks: [code, @core.Block::paragraph("prose", "Text")],
  }).unwrap()
  assert_eq(
    selection_delete_command(mixed.apply(Select(0, 9)).snapshot()),
    None,
  )
  assert_eq(
    selection_delete_command(mixed.apply(Select(0, 14)).snapshot()),
    None,
  )
}

///|
test "section headings are primary and document headings remain explicitly searchable" {
  let choices = block_choices("en")
  assert_false(choices.any(item => item.id == "heading1"))
  for id in ["heading2", "heading3", "heading4"] {
    assert_true(choices.any(item => item.id == id))
  }
  assert_true(
    block_choices("en", query="h1").any(item => item.id == "heading1"),
  )
  let state = @core.State::new(@core.Document::empty()).unwrap()
  let converted = type_commands(state.snapshot(), "b0", "heading4").fold(
    init=state,
    (current, command) => current.apply(command),
  )
  assert_eq(converted.snapshot().document.leaves()[0].kind, @core.Heading(4))
  assert_eq(
    block_type(converted.snapshot(), converted.snapshot().document.leaves()[0]),
    "heading4",
  )
  assert_eq(block_type_label("heading4"), "editor.heading4")
}
