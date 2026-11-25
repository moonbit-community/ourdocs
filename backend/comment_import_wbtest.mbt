///|
test "historical comments preserve provenance across import and account linking" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let initial : @core.Document = {
    blocks: [
      @core.Block::paragraph("first", "Prefix 🧩  Ａ"),
      @core.Block::paragraph("second", "duplicate"),
      @core.Block::paragraph("third", "duplicate"),
    ],
  }
  let (document, _) = store.publish_import(
    alice,
    "product",
    None,
    "Report",
    "a".repeat(32),
    "b".repeat(64),
    initial,
    [],
    1024L,
    1767225600L,
  )
  let url = "https://example.feishu.cn/wiki/F1"
  let source = "feishu:example.feishu.cn:cli_test"
  let primary : CommentImportMessage = {
    id: "M1",
    author: "ou_first",
    text: "Original @charlie message",
    created_at: 1767225600L,
  }
  let reply : CommentImportMessage = {
    id: "M2",
    author: "ou_second",
    text: "Original reply",
    created_at: 1767225660L,
  }
  let thread : CommentImportThread = {
    id: "T1",
    quote: "🧩 A",
    selection: true,
    source_deleted: false,
    source_block: Some("source-block"),
    resolved: false,
    messages: [primary, reply],
  }
  let detached : CommentImportThread = {
    ..thread,
    id: "T2",
    quote: "duplicate",
    resolved: true,
    messages: [{ ..primary, id: "M3", }],
  }
  let input : CommentImportDocument = {
    id: "F1",
    title: "Report",
    url,
    threads: [thread, detached],
  }
  let archive : CommentImportArchive = {
    source,
    authors: { "ou_first": "Original First", "ou_second": "Original Second" },
    documents: [input],
  }
  let destination : CommentImportDestination = {
    space_id: "product",
    owner_id: alice.id,
    documents: { "F1": document.id },
  }

  let dry = store.import_comments(archive, destination)
  assert_eq(
    (dry.threads, dry.messages, dry.anchored, dry.unanchored, dry.resolved),
    (2, 3, 1, 1, 1),
  )
  assert_eq(
    store.document_comments(alice, document.id, false, 0L).threads.length(),
    0,
  )
  let invalid = {
    ..archive,
    documents: [{ ..input, url: "https://example.feishu.cn.invalid/wiki/F1", }],
  }
  let rejected = Ok(store.import_comments(invalid, destination, apply=true)) catch {
    error => Err(error)
  }
  assert_true(rejected is Err(AccountError::Invalid("commentImportDocument")))
  let not_owner = Ok(
    store.import_comments(
      archive,
      { ..destination, owner_id: bob.id, },
      apply=true,
    ),
  ) catch {
    error => Err(error)
  }
  assert_true(not_owner is Err(AccountError::Forbidden))

  let account_count = store.db.query("SELECT count(*) FROM users", [])[0].int(0)
  ignore(store.import_comments(archive, destination, apply=true))
  assert_eq(
    store.db.query("SELECT count(*) FROM users", [])[0].int(0),
    account_count,
  )
  let replay = store.import_comments(archive, destination, apply=true)
  assert_eq(
    (
      replay.threads,
      replay.messages,
      replay.existing_threads,
      replay.existing_messages,
    ),
    (0, 0, 2, 3),
  )
  let open = store.document_comments(alice, document.id, false, 0L).threads[0]
  let resolved = store.document_comments(alice, document.id, true, 0L).threads[0]
  assert_eq(open.source_url, Some(url + "#source-block"))
  assert_eq(open.root.author, "Original First")
  assert_eq(open.root.created_at, "2026-01-01T00:00:00Z")
  assert_true(resolved.target is None)
  assert_eq(resolved.quote, "duplicate")
  let state = store.document_state(alice, document.id).unwrap()
  let session = test_state_session(state, 6832UL)
  defer session.destroy()
  let target = open.target.unwrap()
  let range = session.resolve_text_range(
    @base64.decode(target.anchor),
    @base64.decode(target.focus),
  )
  assert_eq(range.unwrap().text, "🧩  Ａ")
  assert_eq(
    store.notifications(charlie, 0L, false, include_comments=true).unread,
    0,
  )

  let mapping : CommentImportAccounts = {
    space_id: "product",
    owner_id: alice.id,
    source,
    accounts: { "ou_first": charlie.id, "ou_second": charlie.id },
  }
  assert_eq(store.link_comment_import_accounts(mapping), 2)
  assert_eq(
    store.document_comment(alice, document.id, open.id, 0L).replies[0].author,
    "Original Second",
  )
  assert_eq(store.link_comment_import_accounts(mapping, apply=true), 2)
  let linked = store.document_comment(alice, document.id, open.id, 0L)
  assert_eq(linked.thread.root.author, charlie.display_name)
  assert_eq(linked.replies[0].author, charlie.display_name)
  assert_eq(store.link_comment_import_accounts(mapping, apply=true), 0)
  let conflict = Ok(
    store.link_comment_import_accounts(
      { ..mapping, accounts: { "ou_first": alice.id }, },
      apply=true,
    ),
  ) catch {
    error => Err(error)
  }
  assert_true(conflict is Err(AccountError::Conflict))
  ignore(
    store.post_document_comment(
      alice,
      document.id,
      "c".repeat(32),
      "New reply",
      thread=Some(open.id),
    ),
  )
  assert_eq(
    store.notifications(charlie, 0L, false, include_comments=true).unread,
    1,
  )
  assert_eq(
    store.link_comment_import_accounts(mapping, apply=true, unlink=true),
    2,
  )
  assert_eq(
    store.document_comment(alice, document.id, open.id, 0L).thread.root.author,
    "Original First",
  )
}
