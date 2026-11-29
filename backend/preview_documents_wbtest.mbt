///|
test "application seed imports natural structured documents once without overwriting edits" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test(rich_documents=true)
  let (alice, token) = store.login("alice", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let mut has_lists = false
  let mut has_nested = false
  let mut has_quotes = false
  let mut has_divider = false
  let mut has_code = false
  let mut has_link = false
  let mut has_highlight = false
  for
    (id, user) in [
      ("welcome", alice),
      ("product-notes", alice),
      ("design-principles", alice),
      ("weekly-notes", alice),
      ("architecture", bob),
    ] {
    let saved = store.document_state(user, id).unwrap()
    let session = test_state_session(saved, 990UL)
    defer session.destroy()
    let document = session.view().snapshot.document
    assert_eq(document.validate(), None)
    assert_eq(saved.schema_version, session.required_schema())
    assert_eq(saved.revision, 1)
    let (_, legacy) = store.document(user, id).unwrap()
    assert_eq(
      legacy.map(block => block.content),
      document.leaves().map(leaf => leaf.text),
    )
    assert_false(
      document.plain_text().contains("will arrive in a later version"),
    )
    assert_false(
      document.plain_text().contains("This version exposes read operations"),
    )
    match id {
      "welcome" => assert_eq(saved.schema_version, 1)
      "product-notes" => {
        let table_id = "product-notes-review-table"
        let table = document.table(table_id).unwrap()
        assert_eq(table.rows, ["check", "read", "write", "reopen"])
        assert_true(table.merges.is_empty())
        assert_eq(table.fill_column, Some("evidence"))
        assert_true(table.header_row && table.header_column)
        assert_eq(
          document.quote_paths()[document.block_leaves(table_id)[0].id][0],
          @core.list_content_id("product-notes-review-board"),
        )
      }
      "design-principles" =>
        assert_true(document.leaves().any(leaf => leaf.kind is Heading(4)))
      "weekly-notes" => {
        let tasks = document.leaves().filter(leaf => leaf.kind.is_todo())
        assert_true(tasks.any(leaf => leaf.kind.todo_checked()))
        assert_true(tasks.any(leaf => leaf.kind.todo_due() is Some(_)))
        assert_eq(document.mentions().map(mention => mention.user_id), [
          "charlie",
        ])
        let page = store.document_comments(alice, id, false, 0L)
        guard page.threads is [thread] else {
          fail("Expected one seeded comment thread")
        }
        let target = thread.target.unwrap()
        let range = session
          .resolve_text_range(
            @base64.decode(target.anchor),
            @base64.decode(target.focus),
          )
          .unwrap()
        assert_eq(range.text, thread.quote)
        assert_eq(thread.document_revision, 1)
        assert_eq(thread.reply_count, 1)
      }
      "architecture" =>
        assert_true(
          document
          .leaves()
          .any(leaf => {
            leaf.kind.code_filename() == "next_step.mbt" &&
            leaf.kind.code_display().line_numbers
          }),
        )
      _ => ()
    }
    has_quotes = has_quotes ||
      document.blocks.any(block => block is Quote(_, _))
    for leaf in document.leaves() {
      has_lists = has_lists || leaf.kind.is_list()
      has_nested = has_nested || leaf.kind.list_depth() > 0
      has_divider = has_divider || leaf.kind is Divider
      has_code = has_code || leaf.kind is CodeBlock(_)
      has_link = has_link ||
        leaf.runs.any(run => run.marks.any(mark => mark is Link(_)))
      has_highlight = has_highlight ||
        leaf.runs.any(run => run.marks.any(mark => mark is Background(_)))
    }
  }
  assert_true(
    has_lists &&
    has_nested &&
    has_quotes &&
    has_divider &&
    has_code &&
    has_link &&
    has_highlight,
  )
  let before = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(before, 991UL)
  defer session.destroy()
  session.dispatch(Insert("Keep this edit. "))
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  let edited = store.document_state(alice, "welcome").unwrap()
  store.seed_for_test(rich_documents=true)
  assert_eq(store.document_state(alice, "welcome").unwrap().state, edited.state)
  assert_eq(
    store.document_state(alice, "welcome").unwrap().revision,
    edited.revision,
  )
  assert_true(store.current_user(token) is Some(_))
  assert_true(store.document_state(alice, "architecture") is None)
  assert_eq(
    store.db.query("SELECT count(*) FROM document_states", [])[0].int(0),
    5,
  )
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}
