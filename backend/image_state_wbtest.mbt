///|
test "image document saves require same-document attachment identities and protect old writers" {
  let (store, alice, _, _) = attachment_test_setup()
  defer store.close()
  let pending = test_reserve(store, alice, "a".repeat(32), 1000L)
  let content = store.document_state(alice, "welcome").unwrap()
  let session = @collab.Session::join(
    client_id=801UL,
    @base64.decode(content.state),
  ).unwrap()
  defer session.destroy()
  session.dispatch(
    InsertImage(@core.ImageAttributes::new(pending.id, "Diagram")),
  )
  assert_eq(session.required_schema(), 7)
  assert_true(
    store.save_document_state(
      alice,
      "welcome",
      @base64.encode(session.export_update()),
      6,
      content.revision,
    )
    is Invalid,
  )
  assert_true(
    store.save_document_state(
      alice,
      "product-notes",
      @base64.encode(session.export_update()),
      7,
      store.document_state(alice, "product-notes").unwrap().revision,
    )
    is Invalid,
  )
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 2)
  assert_true(session.view().snapshot.document.validate() is None)
  let probe = @collab.Session::join(
    client_id=999UL,
    @base64.decode(content.state),
  ).unwrap()
  defer probe.destroy()
  probe.receive(session.export_update()).unwrap()
  assert_true(probe.view().snapshot.document.validate() is None)
  assert_false(probe.has_pending_updates())
  for leaf in probe.view().snapshot.document.leaves() {
    if leaf.kind is Image(attrs) {
      assert_eq(attrs.attachment_id, pending.id)
    }
  }
  store.db.exec_script(
    "CREATE TRIGGER fail_image_state BEFORE UPDATE ON documents BEGIN SELECT RAISE(ABORT, 'injected failure'); END;",
  )
  assert_true(
    try {
      store.save_document_state(
        alice,
        "welcome",
        @base64.encode(session.export_update()),
        7,
        content.revision,
      )
      |> ignore
      false
    } catch {
      _ => true
    },
  )
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 2)
  store.db.exec_script("DROP TRIGGER fail_image_state;")
  let saved = match
    store.save_document_state(
      alice,
      "welcome",
      @base64.encode(session.export_update()),
      7,
      content.revision,
    ) {
    Saved(saved) => saved
    _ => fail("Image document save failed")
  }
  assert_eq(saved.schema_version, 7)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 8)
  let image = session.view().snapshot.document
    .leaves()
    .iter()
    .find_first(leaf => leaf.kind is Image(_))
    .unwrap()
  session.dispatch(DeleteBlock(image.id))
  let removed = match
    store.save_document_state(
      alice,
      "welcome",
      @base64.encode(session.export_update()),
      7,
      saved.revision,
    ) {
    Saved(saved) => saved
    _ => fail("Image deletion save failed")
  }
  assert_eq(removed.schema_version, 7)
  assert_true(
    store.apply_document_update(
      alice,
      "welcome",
      session.export_update(),
      supported_schema=6,
    )
    is Invalid,
  )
}

///|
test "clipboard placeholders save before reservation and retain document scope" {
  let (store, alice, _, _) = attachment_test_setup()
  defer store.close()
  let nonce = "3".repeat(32)
  let id = @core.clipboard_attachment_id("welcome", alice.id, nonce)
  let content = store.document_state(alice, "welcome").unwrap()
  let session = @collab.Session::join(
    client_id=832UL,
    @base64.decode(content.state),
  ).unwrap()
  defer session.destroy()
  session.dispatch(InsertImage(@core.ImageAttributes::new(id, "Clipboard")))
  let update = @base64.encode(session.export_update())
  assert_true(
    store.save_document_state(alice, "welcome", update, 7, content.revision)
    is Saved(_),
  )
  assert_true(
    store.save_document_state(
      alice,
      "product-notes",
      update,
      7,
      store.document_state(alice, "product-notes").unwrap().revision,
    )
    is Invalid,
  )
  assert_true(
    try {
      store.attachment(alice, "welcome", id, 1000L) |> ignore
      false
    } catch {
      AttachmentMissing => true
      _ => false
    },
  )
  let reserve = fn(now) raise {
    store.reserve_attachment(
      alice,
      "welcome",
      nonce,
      "clipboard.png",
      100,
      "a".repeat(64),
      "image/png",
      attachment_test_limits(),
      now,
      clipboard=true,
    )
  }
  let (attachment, created) = reserve(1000L)
  assert_true(created)
  assert_eq(attachment.id, id)
  let (retried, created) = reserve(1001L)
  assert_false(created)
  assert_eq(retried.id, id)
  assert_eq(store.attachment_space_bytes("product", 1001L), 100L)
  let attempt = store.begin_attachment_upload(
    alice, "welcome", id, "local", 100, 1002L,
  )
  assert_eq(
    store.cancel_attachment(alice, "welcome", id, 1003L).status,
    "cancelled",
  )
  assert_eq(store.attachment_space_bytes("product", 1003L), 0L)
  let (resumed, created) = reserve(1004L)
  assert_false(created)
  assert_eq(resumed.id, id)
  assert_eq(resumed.status, "pending")
  assert_true(
    try {
      store.complete_attachment_upload(alice, "welcome", attempt, 1005L)
      |> ignore
      false
    } catch {
      AttachmentInactive => true
      _ => false
    },
  )
}

///|
test "image representation commits are immutable authorized and quota checked" {
  let (store, alice, bob, charlie) = attachment_test_setup()
  defer store.close()
  let attachment = test_reserve(store, alice, "a".repeat(32), 1000L)
  let original = store.begin_attachment_upload(
    alice,
    "welcome",
    attachment.id,
    "local",
    100,
    1000L,
  )
  let _ = store.complete_attachment_upload(alice, "welcome", original, 1001L)
  let attempt = store.begin_image_upload(
    alice,
    "welcome",
    attachment.id,
    "local",
    1002L,
  )
  assert_true(
    try {
      store.begin_image_upload(alice, "welcome", attachment.id, "local", 1002L)
      |> ignore
      false
    } catch {
      AttachmentBusy => true
      _ => false
    },
  )
  assert_true(
    try {
      store.complete_image_upload(
        alice,
        "welcome",
        attachment.id,
        attempt,
        1,
        1,
        30,
        "b".repeat(64),
        100L,
        1003L,
      )
      |> ignore
      false
    } catch {
      AttachmentLimit => true
      _ => false
    },
  )
  assert_true(
    store.attachment_image(alice, "welcome", attachment.id, 1003L) is None,
  )
  let image = store.complete_image_upload(
    alice,
    "welcome",
    attachment.id,
    attempt,
    1,
    1,
    30,
    "b".repeat(64),
    200L,
    1003L,
  )
  assert_eq(image.width, 1)
  assert_eq(
    store.document_image_dimensions(charlie, "welcome")[attachment.id],
    { width: 1, height: 1, },
  )
  assert_true(store.document_image_dimensions(bob, "welcome").is_empty())
  assert_true(
    store.document_image_dimensions(alice, "product-notes").is_empty(),
  )
  assert_eq(
    store.image_content(charlie, "welcome", attachment.id, 1003L).1.id,
    attempt.id,
  )
  assert_true(store.is_image_object(attempt.id))
  assert_false(store.is_image_object(original.id))
  assert_eq(
    store.attachment_origin_object("local", attempt.object_key).id,
    attempt.id,
  )
  assert_eq(store.attachment_space_bytes("product", 1003L), 130L)
  assert_true(
    try {
      store.begin_image_upload(alice, "welcome", attachment.id, "local", 1004L)
      |> ignore
      false
    } catch {
      AttachmentConflict => true
      _ => false
    },
  )
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}
