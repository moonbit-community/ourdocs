///|
fn body_record(session : @collab.Session, key : String) -> LocalRecord {
  let draft : BodyDraft = {
    version: 1,
    state: @base64.encode(session.export_update()[:]),
  }
  { key, value: @json.ToJson::to_json(draft).stringify(), }
}

///|
test "recovery merges independent writers and keeps concurrent deletion" {
  let initial = @collab.Session::new(client_id=8000UL, initial={
    blocks: [Text("draft", Paragraph, [{ text: "Base text", marks: [], }])],
  }).unwrap()
  defer initial.destroy()
  let a = @collab.Session::join(client_id=8001UL, initial.export_update()).unwrap()
  let b = @collab.Session::join(client_id=8002UL, initial.export_update()).unwrap()
  defer a.destroy()
  defer b.destroy()
  a.dispatch(Select(0, 0))
  a.dispatch(Insert("A "))
  b.dispatch(Select(0, 4))
  b.dispatch(DeleteForward)
  let recovered = @collab.Session::join(
    client_id=8003UL,
    initial.export_update(),
  ).unwrap()
  defer recovered.destroy()
  let records = [body_record(a, "one"), body_record(b, "two")]
  let (restored, failed) = restore_body(recovered, records)
  assert_false(failed)
  assert_true(restored == records)
  let text = recovered.view().snapshot.document.plain_text()
  assert_true(text.contains("A "))
  assert_false(text.contains("Base"))
  let before = recovered.export_update()
  ignore(restore_body(recovered, records))
  assert_eq(recovered.export_update(), before)
}

///|
test "invalid recovery records stay separate from valid recoverable content" {
  let session = @collab.Session::new(client_id=8101UL, initial={
    blocks: [Text("empty", Paragraph, [])],
  }).unwrap()
  defer session.destroy()
  let record = body_record(session, "valid")
  let (restored, failed) = restore_body(session, [
    { key: "bad", value: "not json", },
    record,
  ])
  assert_true(failed)
  assert_true(restored == [record])
  assert_false(session.has_pending_updates())
}

///|
test "incremental draft replay follows dependencies across journal rows and isolates a missing writer prefix" {
  let base = @collab.Session::new(client_id=8300UL, initial={
    blocks: [Text("body", Paragraph, [{ text: "Base", marks: [], }])],
  }).unwrap()
  defer base.destroy()
  let initial = base.export_update()
  let alice = @collab.Session::join(client_id=8301UL, initial).unwrap()
  let bob = @collab.Session::join(client_id=8302UL, initial).unwrap()
  defer alice.destroy()
  defer bob.destroy()
  let updates = []
  alice.observe_updates("test", bytes => updates.push(bytes))
  bob.dispatch(Insert("Remote "))
  alice.receive(bob.diff(base.state_vector()).unwrap()).unwrap()
  alice.dispatch(Select(6, 6))
  alice.dispatch(Insert(" draft"))
  let first : LocalRecord = {
    key: "alice:0",
    value: body_updates_value([updates[0]]),
  }
  let second : LocalRecord = {
    key: "alice:1",
    value: body_updates_value([updates[1]]),
  }
  let replay = @collab.Session::join(client_id=8303UL, initial).unwrap()
  defer replay.destroy()
  let (restored, failed) = restore_body(replay, [second, first])
  assert_false(failed)
  assert_true(restored == [second, first])
  assert_eq(replay.view().snapshot.document, alice.view().snapshot.document)

  let safe = @collab.Session::join(client_id=8304UL, initial).unwrap()
  defer safe.destroy()
  let legacy = body_record(base, "legacy")
  let (restored, failed) = restore_body(safe, [second, legacy])
  assert_true(failed)
  assert_true(restored == [legacy])
  assert_false(safe.has_pending_updates())
  assert_eq(safe.view().snapshot.document, base.view().snapshot.document)
}

///|
test "cached baselines retain independently newer body, title, and contributor revisions" {
  let document : Document = {
    id: "doc",
    space_id: "space",
    title: "Latest title",
    summary: "",
    author: "Author",
    author_id: Some("author"),
    updated_at: "2026-11-09T00:00:00Z",
    title_revision: 9,
  }
  let older : DocumentData = {
    document,
    image_dimensions: Some({ "image": { width: 600, height: 240, } }),
    access: None,
    contributors: Some({
      version: 1,
      people: [{ id: "editor", name: "Editor", }],
    }),
    content: { state: "older", schema_version: 1, revision: 3, updated_at: "", },
  }
  let newer : DocumentData = {
    document: { ..document, title: "Stale title", title_revision: 2, },
    image_dimensions: None,
    access: None,
    contributors: Some({ version: 0, people: [], }),
    content: { state: "newer", schema_version: 1, revision: 7, updated_at: "", },
  }
  fn json(data : DocumentData) -> String {
    Json::object({
      "document": @json.ToJson::to_json(data.document),
      "content": @json.ToJson::to_json(data.content),
      "contributors": @json.ToJson::to_json(data.contributors.unwrap()),
      "image_dimensions": @json.ToJson::to_json(
        data.image_dimensions.unwrap_or(Map([])),
      ),
    }).stringify()
  }
  let first : DocumentData = @json.from_json(
    @json.parse(merged_baseline(json(older), json(newer))),
  )
  let reversed : DocumentData = @json.from_json(
    @json.parse(merged_baseline(json(newer), json(older))),
  )
  assert_eq(first.content.revision, 7)
  assert_eq(first.document.title_revision, 9)
  assert_eq(first.document.title, "Latest title")
  assert_true(first.contributors == older.contributors)
  assert_eq(first.image_dimensions.unwrap()["image"], {
    width: 600,
    height: 240,
  })
  assert_true(first == reversed)
}
