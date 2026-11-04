///|
test "binary envelopes round trip and reject incompatible or truncated data" {
  for kind in [Hello, Sync, Update, Ack, Broadcast, Ping, Pong] {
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
