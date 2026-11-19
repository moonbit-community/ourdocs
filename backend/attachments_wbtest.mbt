///|
fn attachment_test_setup() -> (Store, User, User, User) raise {
  let store = Store::open(":memory:")
  store.seed_for_test()
  let users = store.db
    .query("SELECT * FROM users ORDER BY id", [])
    .map(row_user)
  store.register_attachment_store("local", "fs-test")
  (store, users[0], users[1], users[2])
}

///|
fn attachment_test_limits() -> AttachmentLimits {
  {
    max_bytes: 100,
    pending_per_user: 2,
    space_bytes: 200L,
    reservation_seconds: 60,
    upload_lease_seconds: 10,
  }
}

///|
fn test_reserve(
  store : Store,
  user : User,
  key : String,
  now : Int64,
) -> Attachment raise {
  store.reserve_attachment(
    user,
    "welcome",
    key,
    "image.png",
    100,
    "a".repeat(64),
    "image/png",
    attachment_test_limits(),
    now,
  ).0
}

///|
test "attachment reservation retries preserve identity and enforce request content" {
  let (store, alice, bob, charlie) = attachment_test_setup()
  defer store.close()
  let key = "1".repeat(32)
  let first = test_reserve(store, alice, key, 1000L)
  assert_eq(first.status, "pending")
  assert_eq(first.expires_at, 1060L)
  let (retry, created) = store.reserve_attachment(
    alice,
    "welcome",
    key,
    "image.png",
    100,
    "a".repeat(64),
    "image/png",
    attachment_test_limits(),
    1001L,
  )
  assert_false(created)
  assert_eq(retry.id, first.id)
  assert_true(
    try {
      store.reserve_attachment(
        alice,
        "welcome",
        key,
        "other.png",
        100,
        "a".repeat(64),
        "image/png",
        attachment_test_limits(),
        1001L,
      )
      |> ignore
      false
    } catch {
      AttachmentConflict => true
      _ => false
    },
  )
  assert_true(
    try {
      store.attachment(bob, "welcome", first.id, 1000L) |> ignore
      false
    } catch {
      AttachmentMissing => true
      _ => false
    },
  )
  assert_true(
    try {
      store.attachment(alice, "persistence", first.id, 1000L) |> ignore
      false
    } catch {
      AttachmentMissing => true
      _ => false
    },
  )
  assert_eq(store.attachment(charlie, "welcome", first.id, 1000L).id, first.id)
  assert_true(
    try {
      store.attachment_upload(charlie, "welcome", first.id, 1000L) |> ignore
      false
    } catch {
      AttachmentMissing => true
      _ => false
    },
  )
  assert_true(
    try {
      store.cancel_attachment(charlie, "welcome", first.id, 1000L) |> ignore
      false
    } catch {
      AttachmentMissing => true
      _ => false
    },
  )
  assert_true(
    try {
      test_reserve(store, bob, key, 1000L) |> ignore
      false
    } catch {
      AttachmentMissing => true
      _ => false
    },
  )
}

///|
test "attachment quotas reserve bytes and release cancelled or expired reservations" {
  let (store, alice, _, charlie) = attachment_test_setup()
  defer store.close()
  let first = test_reserve(store, alice, "1".repeat(32), 1000L)
  let _ = test_reserve(store, alice, "2".repeat(32), 1000L)
  assert_true(
    try {
      test_reserve(store, alice, "3".repeat(32), 1000L) |> ignore
      false
    } catch {
      AttachmentLimit => true
      _ => false
    },
  )
  // Space quota includes reservations from other members, not only this user.
  assert_true(
    try {
      test_reserve(store, charlie, "1".repeat(32), 1000L) |> ignore
      false
    } catch {
      AttachmentLimit => true
      _ => false
    },
  )
  assert_eq(
    store.cancel_attachment(alice, "welcome", first.id, 1001L).status,
    "cancelled",
  )
  assert_eq(
    store.cancel_attachment(alice, "welcome", first.id, 1001L).status,
    "cancelled",
  )
  let _ = test_reserve(store, charlie, "1".repeat(32), 1001L)
  let expired = test_reserve(store, alice, "1".repeat(32), 1070L)
  assert_eq(expired.id, first.id)
  assert_eq(expired.status, "cancelled")
  let fresh = test_reserve(store, alice, "3".repeat(32), 1070L)
  assert_eq(fresh.status, "pending")
  assert_eq(
    store.db.query(
      "SELECT COUNT(*) FROM document_attachments WHERE status = 'expired'",
      [],
    )[0].int(0),
    2,
  )
}

///|
test "attachment leases reject concurrent and stale completion without reviving cancelled uploads" {
  let (store, alice, _, charlie) = attachment_test_setup()
  defer store.close()
  let attachment = test_reserve(store, alice, "1".repeat(32), 1000L)
  let first = store.begin_attachment_upload(
    alice,
    "welcome",
    attachment.id,
    "local",
    10,
    1000L,
  )
  assert_true(
    try {
      store.begin_attachment_upload(
        alice,
        "welcome",
        attachment.id,
        "local",
        10,
        1001L,
      )
      |> ignore
      false
    } catch {
      AttachmentBusy => true
      _ => false
    },
  )
  let second = store.begin_attachment_upload(
    alice,
    "welcome",
    attachment.id,
    "local",
    10,
    1011L,
  )
  assert_not_eq(first.object_key, second.object_key)
  assert_true(
    try {
      store.complete_attachment_upload(alice, "welcome", first, 1012L) |> ignore
      false
    } catch {
      AttachmentInactive => true
      _ => false
    },
  )
  let ready = store.complete_attachment_upload(alice, "welcome", second, 1012L)
  assert_eq(ready.status, "ready")
  assert_eq(
    store.attachment_content(charlie, "welcome", attachment.id, 2000L).object_key,
    second.object_key,
  )
  assert_true(
    try {
      store.cancel_attachment(alice, "welcome", attachment.id, 1013L) |> ignore
      false
    } catch {
      AttachmentConflict => true
      _ => false
    },
  )
  assert_true(
    try {
      store.begin_attachment_upload(
        alice,
        "welcome",
        attachment.id,
        "local",
        10,
        1013L,
      )
      |> ignore
      false
    } catch {
      AttachmentConflict => true
      _ => false
    },
  )
  let cancelled = test_reserve(store, alice, "2".repeat(32), 1013L)
  let attempt = store.begin_attachment_upload(
    alice,
    "welcome",
    cancelled.id,
    "local",
    10,
    1013L,
  )
  let _ = store.cancel_attachment(alice, "welcome", cancelled.id, 1014L)
  assert_true(
    try {
      store.complete_attachment_upload(alice, "welcome", attempt, 1015L)
      |> ignore
      false
    } catch {
      AttachmentInactive => true
      _ => false
    },
  )
  let collectable = store.expired_attachment_attempts(5000L)
  assert_eq(collectable.length(), 2)
  assert_true(collectable.iter().all(a => a.id != second.id))
  assert_eq(
    store.db.query("SELECT COUNT(*) FROM attachment_objects", [])[0].int(0),
    1,
  )
}

///|
test "attachment completion rechecks membership and rolls back failed database commits" {
  let (store, alice, _, _) = attachment_test_setup()
  defer store.close()
  let attachment = test_reserve(store, alice, "1".repeat(32), 1000L)
  let attempt = store.begin_attachment_upload(
    alice,
    "welcome",
    attachment.id,
    "local",
    10,
    1000L,
  )
  store.db.exec_script(
    "CREATE TRIGGER fail_attachment BEFORE INSERT ON attachment_objects BEGIN SELECT RAISE(ABORT, 'injected failure'); END;",
  )
  assert_true(
    try {
      store.complete_attachment_upload(alice, "welcome", attempt, 1001L)
      |> ignore
      false
    } catch {
      _ => true
    },
  )
  assert_eq(
    store.attachment(alice, "welcome", attachment.id, 1001L).status,
    "pending",
  )
  assert_eq(
    store.db.query("SELECT COUNT(*) FROM attachment_objects", [])[0].int(0),
    0,
  )
  store.db.exec_script("DROP TRIGGER fail_attachment;")
  // Move the account's main space before revoking document membership.
  store.db.execute(
    "INSERT INTO space_members VALUES ('engineering', 'charlie')",
    [],
  )
  |> ignore
  store.db.execute(
    "UPDATE users SET main_space_id = 'engineering' WHERE id = 'charlie'",
    [],
  )
  |> ignore
  let charlie = row_user(
    store.db.query("SELECT * FROM users WHERE id = 'charlie'", [])[0],
  )
  let other = test_reserve(store, charlie, "2".repeat(32), 1000L)
  let other_attempt = store.begin_attachment_upload(
    charlie,
    "welcome",
    other.id,
    "local",
    10,
    1000L,
  )
  store.db.execute(
    "DELETE FROM space_members WHERE user_id = 'charlie' AND space_id = 'product'",
    [],
  )
  |> ignore
  assert_true(
    try {
      store.complete_attachment_upload(charlie, "welcome", other_attempt, 1001L)
      |> ignore
      false
    } catch {
      AttachmentMissing => true
      _ => false
    },
  )
  assert_eq(
    store.complete_attachment_upload(alice, "welcome", attempt, 1001L).status,
    "ready",
  )
}

///|
test "attachment identities cannot silently move and expiration prevents publication" {
  let (store, alice, _, _) = attachment_test_setup()
  defer store.close()
  store.register_attachment_store("local", "fs-test")
  assert_true(
    try {
      store.register_attachment_store("local", "other-path")
      false
    } catch {
      _ => true
    },
  )
  let attachment = test_reserve(store, alice, "1".repeat(32), 1000L)
  let attempt = store.begin_attachment_upload(
    alice,
    "welcome",
    attachment.id,
    "local",
    100,
    1000L,
  )
  assert_eq(
    store.attachment(alice, "welcome", attachment.id, 1060L).status,
    "expired",
  )
  assert_true(
    try {
      store.complete_attachment_upload(alice, "welcome", attempt, 1060L)
      |> ignore
      false
    } catch {
      AttachmentInactive => true
      _ => false
    },
  )
  assert_eq(
    store.cancel_attachment(alice, "welcome", attachment.id, 1060L).status,
    "expired",
  )
  store.db.execute("DELETE FROM documents WHERE id = 'welcome'", []) |> ignore
  assert_eq(store.expired_attachment_attempts(5000L).length(), 1)
  store.release_attachment_attempt(attempt.id, 5000L)
  store.forget_attachment_attempt(attempt.id)
  assert_eq(store.expired_attachment_attempts(9000L).length(), 0)
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}

///|
test "rejected attachment configurations leave the last working store registry intact" {
  let (store, _, _, _) = attachment_test_setup()
  defer store.close()
  assert_true(
    try {
      store.configure_attachment_stores({ "new": "new-location" })
      false
    } catch {
      _ => true
    },
  )
  assert_eq(store.attachment_store_ids().length(), 1)
  assert_true(
    try {
      store.configure_attachment_stores({
        "local": "changed-location",
        "new": "new-location",
      })
      false
    } catch {
      _ => true
    },
  )
  assert_eq(store.attachment_store_ids().length(), 1)
  store.configure_attachment_stores({ "local": "fs-test" })
  store.configure_attachment_stores({
    "local": "fs-test",
    "new": "new-location",
  })
  assert_eq(store.attachment_store_ids().length(), 2)
}
