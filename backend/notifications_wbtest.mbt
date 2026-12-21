///|
fn add_test_mention(
  session : @collab.Session,
  id : String,
  recipient : String,
  name : String,
) -> Unit {
  let doc = session.view().snapshot.document
  let last = doc.leaves().last().unwrap()
  let end = last.start + last.text.length()
  session.dispatch_group([
    Replace(end, end, " @"),
    InsertMention(end + 1, end + 2, { id, user_id: recipient, name, }),
  ])
}

///|
fn elapse_mention_cooldowns(store : Store) -> Unit raise {
  store.db.exec_script("UPDATE document_mentions SET deliver_at = 0;")
}

///|
test "new comments notify document credits and replies notify the thread starter" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let document = "welcome"
  fn inbox(user : User) -> Array[(String?, String?)] raise {
    store.notifications(user, 0L, false, include_comments=true).items.map(item => {
      (item.thread_id, item.comment_kind)
    })
  }
  guard store.create_document_share(alice, document, "editor")
    is { "token": String(token), .. } else {
    fail("Expected an editable share token")
  }
  assert_eq(store.claim_document_share(bob, token), document)
  let first = store.post_document_comment(
    bob,
    document,
    "1".repeat(32),
    "A new comment",
  )
  assert_eq(inbox(alice), [(Some(first), Some("comment"))])
  assert_eq(inbox(charlie), [])
  assert_eq(inbox(bob), [])

  assert_true(
    store.rename_document(charlie, document, "Charlie's edit", 1) is Renamed(_),
  )
  let request = "2".repeat(32)
  let thread = store.post_document_comment(
    bob, document, request, "Review this",
  )
  assert_eq(
    store.post_document_comment(bob, document, request, "Review this"),
    thread,
  )
  assert_eq(inbox(alice), [
    (Some(thread), Some("comment")),
    (Some(first), Some("comment")),
  ])
  assert_eq(inbox(charlie), [(Some(thread), Some("comment"))])
  assert_eq(inbox(bob), [])

  ignore(
    store.post_document_comment(
      alice,
      document,
      "3".repeat(32),
      "A reply",
      thread=Some(thread),
    ),
  )
  assert_eq(inbox(charlie), [(Some(thread), Some("comment"))])
  assert_eq(inbox(bob), [(Some(thread), Some("reply"))])

  let mentioned = store.post_document_comment(
    alice,
    document,
    "4".repeat(32),
    "@charlie @alice",
  )
  assert_eq(inbox(charlie), [
    (Some(mentioned), Some("mention")),
    (Some(thread), Some("comment")),
  ])
  assert_eq(inbox(alice).length(), 2)

  assert_true(
    store.rename_document(bob, document, "Bob's edit", 2) is Renamed(_),
  )
  store.remove_document_share(alice, document, bob.id)
  ignore(store.post_document_comment(charlie, document, "5".repeat(32), "@bob"))
  ignore(
    store.post_document_comment(
      charlie,
      document,
      "6".repeat(32),
      "Follow-up",
      thread=Some(thread),
    ),
  )
  assert_eq(store.claim_document_share(bob, token), document)
  assert_eq(inbox(bob), [(Some(thread), Some("reply"))])
}

///|
test "upgrading comment notifications preserves read state and allocated IDs" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  store.db.exec_script(
    (
      #|DROP TABLE document_comment_notifications;
      #|CREATE TABLE document_comment_notifications (
      #|  id INTEGER PRIMARY KEY AUTOINCREMENT,
      #|  message_id TEXT NOT NULL REFERENCES document_comment_messages(id) ON DELETE CASCADE,
      #|  recipient_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      #|  kind TEXT NOT NULL CHECK(kind IN ('reply', 'mention')),
      #|  created_at TEXT NOT NULL DEFAULT(strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
      #|  read_at TEXT,
      #|  UNIQUE(message_id, recipient_id)
      #|);
      #|CREATE INDEX comment_notifications_by_recipient ON document_comment_notifications(recipient_id, id DESC);
    ),
  )
  let thread = store.post_document_comment(
    alice,
    "welcome",
    "1".repeat(32),
    "Original",
  )
  ignore(
    store.post_document_comment(
      charlie,
      "welcome",
      "2".repeat(32),
      "Reply",
      thread=Some(thread),
    ),
  )
  store.read_notifications(alice, Some(-1L), include_comments=true)
  ignore(
    store.post_document_comment(
      charlie,
      "welcome",
      "3".repeat(32),
      "Another reply",
      thread=Some(thread),
    ),
  )
  store.db.exec_script(
    "DELETE FROM document_comment_notifications WHERE id = 2;",
  )
  let before = store.notifications(alice, 0L, false, include_comments=true).items[0]
  store.db.execute("DELETE FROM database_migrations", []) |> ignore
  store.migrate_database() |> ignore
  store.migrate_database() |> ignore
  let comment = store.post_document_comment(
    charlie,
    "welcome",
    "4".repeat(32),
    "New comment",
  )
  let items = store.notifications(alice, 0L, false, include_comments=true).items
  assert_eq(items.map(item => item.id), ["-3", "-1"])
  assert_eq(items[0].thread_id, Some(comment))
  assert_eq(items[0].comment_kind, Some("comment"))
  assert_eq(items[1].thread_id, before.thread_id)
  assert_eq(items[1].created_at, before.created_at)
  assert_eq(items[1].comment_kind, Some("reply"))
  assert_false(items[1].unread)
}

///|
test "the opt-in inbox pages and marks both notification sources" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let state = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(state, 2810UL)
  defer session.destroy()
  let occurrence = "00000000000000000000000000000001"
  add_test_mention(session, occurrence, charlie.id, charlie.display_name)
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  elapse_mention_cooldowns(store)
  for index in 10..<40 {
    let request = index.to_string() + "a".repeat(30)
    ignore(
      store.post_document_comment(alice, "welcome", request, "Review @charlie"),
    )
  }
  store.db.exec_script(
    (
      #|UPDATE document_mentions SET created_at = '2026-01-01T00:00:00Z';
      #|UPDATE document_comment_notifications SET created_at = '2026-01-01T00:00:00Z';
    ),
  )
  let legacy = store.notifications(charlie, 0L, false)
  assert_eq(legacy.unread, 1)
  assert_eq(legacy.items.map(item => item.mention_id), [occurrence])
  assert_eq(legacy.items[0].thread_id, None)
  let first = store.notifications(charlie, 0L, false, include_comments=true)
  assert_eq(first.unread, 31)
  assert_eq(first.items.length(), 30)
  assert_eq(first.items[0].id, "-30")
  assert_eq(first.items[29].id, "1")
  assert_eq(first.next, Some("1"))
  let last = store.notifications(charlie, 1L, false, include_comments=true)
  assert_eq(last.items.map(item => item.id), ["-1"])
  assert_eq(last.next, None)
  let after_comment = store.notifications(
    charlie,
    -2L,
    false,
    include_comments=true,
  )
  assert_eq(after_comment.items.map(item => item.id), ["1", "-1"])
  store.read_notifications(charlie, Some(-1L), include_comments=true)
  assert_eq(store.notifications(charlie, 0L, false).unread, 1)
  store.read_notifications(charlie, None)
  assert_eq(store.notifications(charlie, 0L, true).items.length(), 0)
  let comment_unread = store.notifications(
    charlie,
    0L,
    true,
    include_comments=true,
  )
  assert_eq(comment_unread.unread, 29)
  assert_eq(comment_unread.items.length(), 29)
  store.read_notifications(charlie, None, include_comments=true)
  assert_eq(
    store.notifications(charlie, 0L, true, summary=true, include_comments=true).unread,
    0,
  )
}

///|
test "mention delivery is authorized, durable, and unique across undo and redo" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  assert_eq(
    store.mention_candidates(alice, "welcome", "").map(person => person.id),
    [alice.id, charlie.id],
  )
  assert_eq(
    store.mention_candidates(alice, "welcome", "ALICE").map(person => person.id),
    [alice.id],
  )
  assert_true(
    try {
      ignore(store.mention_candidates(bob, "welcome", ""))
      false
    } catch {
      AccountError::Missing => true
      _ => false
    },
  )
  let initial = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(initial, 2820UL)
  defer session.destroy()
  add_test_mention(
    session,
    "00000000000000000000000000000001",
    charlie.id,
    charlie.display_name,
  )
  assert_eq(session.required_schema(), 11)
  let update = session.export_update()
  assert_true(
    store.apply_document_update(alice, "welcome", update, supported_schema=10)
    is Invalid,
  )
  assert_eq(store.notifications(charlie, 0L, false).unread, 0)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 2)
  store.db.exec_script(
    "CREATE TRIGGER fail_inbox BEFORE INSERT ON document_mentions BEGIN SELECT RAISE(ABORT, 'fail inbox'); END;",
  )
  assert_true(
    try {
      ignore(store.apply_document_update(alice, "welcome", update))
      false
    } catch {
      _ => true
    },
  )
  assert_eq(
    store.document_state(alice, "welcome").unwrap().revision,
    initial.revision,
  )
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 2)
  store.db.exec_script("DROP TRIGGER fail_inbox;")
  guard store.apply_document_update(alice, "welcome", update) is Saved(saved) else {
    fail("Mention state must persist")
  }
  assert_eq(saved.schema_version, 11)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 12)
  guard store.apply_document_update(alice, "welcome", update) is Saved(retry) else {
    fail("Replayed update must be acknowledged")
  }
  assert_eq(retry.revision, saved.revision)
  assert_eq(
    store.db.query(
      "SELECT deliver_at - unixepoch(created_at) FROM document_mentions",
      [],
    )[0].int(0),
    300,
  )
  assert_eq(store.notifications(charlie, 0L, false).items.length(), 0)
  assert_eq(store.notifications(charlie, 0L, false, summary=true).unread, 0)
  store.read_notifications(charlie, Some(1L))
  store.read_notifications(charlie, None)
  elapse_mention_cooldowns(store)
  let inbox = store.notifications(charlie, 0L, false)
  assert_eq(inbox.unread, 1)
  assert_eq(
    inbox.items[0].mention_id,
    session.view().snapshot.document.mentions()[0].id,
  )
  assert_eq(inbox.items[0].actor, alice.display_name)
  store.read_notifications(alice, Some(1L))
  assert_eq(store.notifications(charlie, 0L, true).unread, 1)
  store.read_notifications(charlie, None)
  assert_eq(store.notifications(charlie, 0L, true).items.length(), 0)
  assert_eq(store.notifications(charlie, 0L, false).items.length(), 1)
  session.dispatch(Undo)
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  assert_eq(session.view().snapshot.document.mentions().length(), 0)
  session.dispatch(Redo)
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  assert_eq(store.notifications(charlie, 0L, false).unread, 0)
  assert_eq(store.notifications(charlie, 0L, false).items.length(), 1)
  let leaves = session.view().snapshot.document.leaves()
  let mentioned_block = leaves.last().unwrap().id
  session.dispatch(MoveBlock(mentioned_block, leaves[0].id, false))
  assert_eq(session.view().snapshot.document.leaves()[0].id, mentioned_block)
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  assert_eq(
    store.notifications(charlie, 0L, false).items[0].mention_id,
    inbox.items[0].mention_id,
  )
  assert_eq(store.notifications(charlie, 0L, false).items.length(), 1)
  add_test_mention(
    session,
    "00000000000000000000000000000002",
    bob.id,
    bob.display_name,
  )
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  let share = store.create_document_share(alice, "welcome", "viewer")
  guard share is { "token": String(token), .. } else {
    fail("Missing share token")
  }
  ignore(store.claim_document_share(bob, token))
  assert_eq(
    store.mention_profile(alice, "welcome", bob.id).unwrap().access,
    "shared",
  )
  assert_eq(
    store.mention_profile(bob, "welcome", alice.id).unwrap().access,
    "member",
  )
  assert_eq(
    store.mention_candidates(alice, "welcome", "BoB").map(person => person.id),
    [bob.id],
  )
  elapse_mention_cooldowns(store)
  assert_eq(store.notifications(bob, 0L, false).items.length(), 0)
  add_test_mention(
    session,
    "00000000000000000000000000000003",
    bob.id,
    bob.display_name,
  )
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  elapse_mention_cooldowns(store)
  assert_eq(store.notifications(bob, 0L, false).unread, 1)
  store.remove_document_share(alice, "welcome", bob.id)
  assert_eq(store.notifications(bob, 0L, false).items.length(), 0)
  assert_eq(store.notifications(bob, 0L, false, summary=true).unread, 0)
  assert_eq(store.mention_candidates(alice, "welcome", "bob").length(), 0)
}

///|
test "removing a pending mention cancels its reminder even when redone" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let state = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(state, 2840UL)
  defer session.destroy()
  add_test_mention(
    session,
    "00000000000000000000000000000001",
    charlie.id,
    charlie.display_name,
  )
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  session.dispatch(Undo)
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  session.dispatch(Redo)
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  add_test_mention(
    session,
    "00000000000000000000000000000002",
    charlie.id,
    charlie.display_name,
  )
  add_test_mention(
    session,
    "00000000000000000000000000000003",
    alice.id,
    alice.display_name,
  )
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  assert_eq(session.view().snapshot.document.mentions().length(), 3)
  elapse_mention_cooldowns(store)
  assert_eq(
    store.notifications(charlie, 0L, false).items.map(item => item.mention_id),
    ["00000000000000000000000000000002"],
  )
  assert_eq(store.notifications(alice, 0L, false).items.length(), 0)
}

///|
test "upgrading a legacy inbox keeps existing reminders visible" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  store.db.exec_script(
    "ALTER TABLE document_mentions DROP COLUMN deliver_at; ALTER TABLE document_mentions DROP COLUMN todo_preview;",
  )
  store.db.execute(
    "INSERT INTO document_mentions(document_id, mention_id, recipient_id) VALUES ('welcome', 'legacy', ?)",
    [Text(charlie.id)],
  )
  |> ignore
  store.db.execute("DELETE FROM database_migrations", []) |> ignore
  store.migrate_database() |> ignore
  let inbox = store.notifications(charlie, 0L, false)
  assert_eq(inbox.unread, 1)
  assert_eq(inbox.items.map(item => item.mention_id), ["legacy"])
  assert_eq(inbox.items[0].todo_preview, None)
}

///|
test "a pending space invite can be mentioned without creating any reminder" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let origin = "https://docs.example.test"
  store.invite_to_space(alice, "product", "unknown@example.com", origin)
  store.invite_to_space(alice, "product", "bob@example.com", origin)
  assert_true(store.mention_candidates(alice, "welcome", "bob").is_empty())
  assert_true(store.mention_candidates(alice, "welcome", "unknown").is_empty())
  let account =
    #|INSERT INTO account_profiles(user_id,email,verified_at) VALUES ('bob','bob@example.com',unixepoch());
    #|INSERT INTO mention_email_preferences(user_id,enabled_at) VALUES ('bob',unixepoch()-8000);
  store.db.exec_script(account)
  assert_eq(
    store.mention_candidates(alice, "welcome", "bob").map(person => person.id),
    [bob.id],
  )
  assert_true(
    store
    .mention_candidates(alice, "welcome", "bob", include_invited=false)
    .is_empty(),
  )
  assert_eq(
    store.mention_profile(alice, "welcome", bob.id).unwrap().access,
    "invited",
  )
  assert_true(store.mention_profile(bob, "welcome", alice.id) is None)
  assert_true(store.document_access(bob, "welcome") is None)
  let state = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(state, 2850UL)
  defer session.destroy()
  let pending_id = "00000000000000000000000000000003"
  add_test_mention(session, pending_id, bob.id, bob.display_name)
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  let body = store.db.query(
    "SELECT body FROM account_email_outbox WHERE purpose='invitation' AND recipient='bob@example.com'",
    [],
  )[0].text(0)
  let start = body.find("/invitations/").unwrap() + "/invitations/".length()
  let code = body[start:start + 32].to_owned()
  assert_true(store.accept_space_invitation(bob, code) is Some(_))
  assert_eq(
    store.mention_profile(alice, "welcome", bob.id).unwrap().access,
    "member",
  )
  store.db.exec_script(
    "UPDATE document_mentions SET deliver_at=unixepoch()-4000;",
  )
  assert_true(store.notifications(bob, 0L, false).items.is_empty())
  store.queue_missed_mention_mail()
  assert_eq(
    store.db.query(
      "SELECT count(*) FROM account_email_outbox WHERE purpose='missed_mentions'",
      [],
    )[0].int(0),
    0,
  )
  let member_id = "00000000000000000000000000000004"
  add_test_mention(session, member_id, bob.id, bob.display_name)
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  elapse_mention_cooldowns(store)
  assert_eq(
    store.notifications(bob, 0L, false).items.map(item => item.mention_id),
    [member_id],
  )
}

///|
test "a to-do mention previews the text saved by the end of its cooldown" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let state = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(state, 2851UL)
  defer session.destroy()
  let leaf = session.view().snapshot.document.leaves().last().unwrap()
  let end = leaf.start + leaf.text.length()
  session.dispatch_group([Select(end, end), SetKind(Todo(false, 0))])
  let id = "00000000000000000000000000000005"
  add_test_mention(session, id, charlie.id, charlie.display_name)
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  assert_true(store.notifications(charlie, 0L, false).items.is_empty())
  let append = (text : String) => {
    let leaf = session.view().snapshot.document.leaves().last().unwrap()
    let end = leaf.start + leaf.text.length()
    session.dispatch(Replace(end, end, text))
  }
  append(" Review the release notes")
  let expected = session.view().snapshot.document.leaves().last().unwrap().text
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  elapse_mention_cooldowns(store)
  assert_eq(
    store.notifications(charlie, 0L, false).items[0].todo_preview,
    Some(expected),
  )
  append(" after publication")
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  assert_eq(
    store.notifications(charlie, 0L, false).items[0].todo_preview,
    Some(expected),
  )
}
