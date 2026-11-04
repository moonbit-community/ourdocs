///|
fn inbox_provider() -> LiveProvider {
  let session = @collab.Session::new(client_id=1201UL, initial={
    blocks: [Text("inbox", Paragraph, [{ text: "Content", marks: [], }])],
  }).unwrap()
  LiveProvider::new(session, "inbox-test", "inbox", {
    state: "",
    schema_version: 1,
    revision: 1,
    updated_at: "",
  })
}

///|
test "IME inbox retains causal packets and only the latest full presence snapshot" {
  let provider = inbox_provider()
  defer provider.session.destroy()
  let update = @sync.packet(Broadcast, revision=2)
  let ack = @sync.packet(Ack, sequence=1, revision=2)
  assert_true(provider.enqueue_incoming(update, 120))
  for index in 0..<100 {
    let presence = @sync.packet(Presence, sequence=index)
    assert_true(provider.enqueue_incoming(presence, 80 + index))
    assert_true(provider.enqueue_incoming(@sync.packet(Pong), 20))
  }
  assert_true(provider.enqueue_incoming(ack, 60))
  assert_true(provider.incoming == [update, ack])
  assert_true(
    provider.incoming_presence == Some(@sync.packet(Presence, sequence=99)),
  )
  assert_eq(provider.incoming_size, 120 + 179 + 60)
}

///|
test "coalesced presence keeps byte bounds and never discards content packets" {
  let provider = inbox_provider()
  defer provider.session.destroy()
  assert_true(provider.enqueue_incoming(@sync.packet(Presence), 2000000))
  assert_true(provider.enqueue_incoming(@sync.packet(Presence), 100))
  assert_eq(provider.incoming_size, 100)
  assert_true(!provider.enqueue_incoming(@sync.packet(Presence), 4326001))
  assert_eq(provider.incoming_size, 100)
  assert_eq(provider.incoming_presence_size, 100)
  for _ in 0..<64 {
    assert_true(provider.enqueue_incoming(@sync.packet(Broadcast), 20))
  }
  assert_true(!provider.enqueue_incoming(@sync.packet(Ack), 20))
  assert_eq(provider.incoming.length(), 64)
  assert_eq(provider.incoming_size, 100 + 64 * 20)
}
