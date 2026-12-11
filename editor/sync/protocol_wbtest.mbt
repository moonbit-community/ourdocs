///|
test "binary envelopes round trip and reject incompatible or truncated data" {
  for
    kind in [
      Hello,
      Sync,
      Update,
      Ack,
      Broadcast,
      Ping,
      Pong,
      Awareness,
      Presence,
    ] {
    let value = packet(
      kind,
      sequence=17,
      revision=42,
      updated_at="2026-11-02T00:00:00Z",
      vector=b"\x00\x01",
      update=b"\x00\xff\x03",
    )
    assert_true(decode(encode(value)).unwrap() == value)
  }
  assert_true(decode(b"") is Err(_))
  let valid = encode(packet(Hello, vector=b"\x00"))
  for size in 0..<valid.length() {
    assert_true(decode(valid[:size].to_owned()) is Err(_))
  }
  let bad = valid.to_array()
  bad[2] = b'\x02'
  assert_true(decode(Bytes::from_array(bad)) is Err(_))
  let bad = valid.to_array()
  bad[3] = b'\xff'
  assert_true(decode(Bytes::from_array(bad)) is Err(_))
  let bad = valid.to_array()
  bad[12] = b'\x7f'
  assert_true(decode(Bytes::from_array(bad)) is Err(_))
  assert_true(decode(Bytes::make(max_packet + 1, b'\x00')) is Err(_))
}

///|
test "presence payloads bound ephemeral state without accepting duplicate peers" {
  let cursor : Cursor = { anchor: "AA==", focus: "AQ==", }
  assert_true(decode_cursor(encode_cursor(cursor)).unwrap() == cursor)
  assert_true(decode_cursor(b"bad-json") is Err(_))
  assert_true(
    decode_cursor(encode_cursor({ anchor: "", focus: "AQ==", })) is Err(_),
  )
  assert_true(decode_cursor(Bytes::make(1025, b'\x00')) is Err(_))
  let entry : Member = {
    peer_id: 1,
    user_id: "alice",
    name: "Alice",
    color: 2,
    cursor,
  }
  let roster : Roster = {
    self_id: 1,
    members: [entry],
    contributors_version: Some(4),
  }
  assert_true(decode_roster(encode_roster(roster)).unwrap() == roster)
  assert_true(
    decode_roster(b"{\"self_id\":1,\"members\":[]}").unwrap().contributors_version
    is None,
  )
  assert_true(
    decode_roster(encode_roster({ ..roster, members: [entry, entry], }))
    is Err(_),
  )
  assert_true(
    decode_roster(encode_roster({ ..roster, self_id: 0, members: [], }))
    is Err(_),
  )
  assert_true(decode_roster(Bytes::make(131073, b'\x00')) is Err(_))
}

///|
test "schema capabilities keep list and order readers distinct" {
  assert_eq(schema_capability(""), 1)
  assert_eq(schema_capability("awareness-v1"), 1)
  assert_eq(schema_capability("awareness-v1;block-order-v1"), 2)
  assert_eq(schema_capability(capabilities), 13)
  assert_eq(schema_capability(math_capabilities), 14)
  assert_eq(schema_capability(block_math_capabilities), 15)
  assert_eq(schema_capability(todo_due_capabilities), 12)
  let hello = packet(Hello, updated_at=capabilities)
  assert_true(decode(encode(hello)).unwrap() == hello)
  let math_hello = packet(Hello, updated_at=math_capabilities)
  assert_true(decode(encode(math_hello)).unwrap() == math_hello)
  assert_eq(schema_capability(mention_capabilities), 11)
  assert_eq(
    schema_capability(
      "awareness-v1;block-order-v1;list-v2;code-v1;divider-v1;image-v1;table-v1;todo-v1;heading4-v1",
    ),
    10,
  )
  assert_eq(
    schema_capability(
      "awareness-v1;block-order-v1;list-v2;code-v1;divider-v1;image-v1;table-v1",
    ),
    8,
  )
  assert_eq(schema_capability("awareness-v1;block-order-v1;list-v2;code-v1"), 5)
  assert_eq(schema_capability("awareness-v1;block-order-v1;list-v2"), 4)
  assert_eq(schema_capability("awareness-v1;block-order-v1;list-v1"), 3)
  assert_eq(schema_capability("unknown;list-v1"), 1)
}
