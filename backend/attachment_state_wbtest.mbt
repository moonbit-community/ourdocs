///|
test "file attachment blocks require a ready attachment with matching metadata and schema" {
  let (store, alice, _, _) = attachment_test_setup()
  defer store.close()
  let (file, _) = store.reserve_attachment(
    alice,
    "welcome",
    "b".repeat(32),
    "report.docx",
    90,
    "a".repeat(64),
    "application/octet-stream",
    attachment_test_limits(),
    1000L,
  )
  let baseline = store.document_state(alice, "welcome").unwrap()
  let session = @collab.Session::join(
    client_id=254UL,
    @base64.decode(baseline.state),
  ).unwrap()
  defer session.destroy()
  let attrs : @core.AttachmentAttributes = {
    attachment_id: file.id,
    filename: file.filename,
    size: file.size,
  }
  session.dispatch(SetKind(Attachment(attrs)))
  assert_eq(session.required_schema(), 16)
  let update = session.export_update()
  assert_true(store.apply_document_update(alice, "welcome", update) is Invalid)
  let attempt = store.begin_attachment_upload(
    alice,
    "welcome",
    file.id,
    "local",
    10,
    1001L,
  )
  assert_eq(
    store.complete_attachment_upload(alice, "welcome", attempt, 1002L).status,
    "ready",
  )
  assert_true(
    store.apply_document_update(alice, "welcome", update, supported_schema=15)
    is Invalid,
  )
  let other = store.document_state(alice, "product-notes").unwrap()
  let foreign = @collab.Session::join(
    client_id=256UL,
    @base64.decode(other.state),
  ).unwrap()
  defer foreign.destroy()
  foreign.dispatch(SetKind(Attachment(attrs)))
  assert_true(
    store.apply_document_update(alice, "product-notes", foreign.export_update())
    is Invalid,
  )
  session.dispatch(Undo)
  session.dispatch(SetKind(Attachment({ ..attrs, filename: "spoof.docx", })))
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Invalid,
  )
  let saved = match store.apply_document_update(alice, "welcome", update) {
    Saved(saved) => saved
    _ => fail("Attachment document update failed.")
  }
  assert_eq(saved.schema_version, 16)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 17)
  let restored = @collab.Session::join(
    client_id=255UL,
    @base64.decode(saved.state),
  ).unwrap()
  defer restored.destroy()
  assert_true(
    restored.view().snapshot.document
    .leaves()
    .any(leaf => leaf.kind == Attachment(attrs)),
  )
}
