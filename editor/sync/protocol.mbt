///|
/// Ourdocs protocol v1. Separate from y-websocket's wire protocol.
pub let max_packet : Int32 = 2163000

///|
/// Raw CRDT payload limit, before WebSocket framing or base64 encoding.
pub let max_document_bytes : Int32 = 2097152

///|
let mention_capabilities : String = "awareness-v1;block-order-v1;list-v2;code-v1;divider-v1;image-v1;table-v1;todo-v1;heading4-v1;mention-v1"

///|
let todo_due_capabilities : String = mention_capabilities + ";todo-due-v1"

///|
pub let capabilities : String = todo_due_capabilities + ";code-lang-v1"

///|
pub let math_capabilities : String = capabilities + ";inline-math-v1"

///|
pub let block_math_capabilities : String = math_capabilities + ";math-block-v1"

///|
pub let attachment_capabilities : String = block_math_capabilities +
  ";attachment-v1"

///|
pub fn schema_capability(value : String) -> Int32 {
  if value == attachment_capabilities {
    16
  } else if value == block_math_capabilities {
    15
  } else if value == math_capabilities {
    14
  } else if value == capabilities {
    13
  } else if value == todo_due_capabilities {
    12
  } else if value == mention_capabilities {
    11
  } else if value ==
    "awareness-v1;block-order-v1;list-v2;code-v1;divider-v1;image-v1;table-v1;todo-v1;heading4-v1" {
    10
  } else if value ==
    "awareness-v1;block-order-v1;list-v2;code-v1;divider-v1;image-v1;table-v1;todo-v1" {
    9
  } else if value ==
    "awareness-v1;block-order-v1;list-v2;code-v1;divider-v1;image-v1;table-v1" {
    8
  } else if value ==
    "awareness-v1;block-order-v1;list-v2;code-v1;divider-v1;image-v1" {
    7
  } else if value == "awareness-v1;block-order-v1;list-v2;code-v1;divider-v1" {
    6
  } else if value == "awareness-v1;block-order-v1;list-v2;code-v1" {
    5
  } else if value == "awareness-v1;block-order-v1;list-v2" {
    4
  } else if value == "awareness-v1;block-order-v1;list-v1" {
    3
  } else if value == "awareness-v1;block-order-v1" {
    2
  } else {
    1
  }
}

///|
#derive(Eq)
pub(all) enum Kind {
  Hello
  Sync
  Update
  Ack
  Broadcast
  Ping
  Pong
  Awareness
  Presence
}

///|
#derive(Eq)
pub(all) struct Packet {
  kind : Kind
  sequence : Int32
  revision : Int32
  updated_at : String
  vector : Bytes
  update : Bytes
}

///|
pub fn packet(
  kind : Kind,
  sequence~ : Int32 = 0,
  revision~ : Int32 = 0,
  updated_at~ : String = "",
  vector~ : Bytes = b"",
  update~ : Bytes = b"",
) -> Packet {
  { kind, sequence, revision, updated_at, vector, update, }
}

///|
pub fn encode(value : Packet) -> Bytes {
  let output = @buffer.Buffer()
  output.write_bytesview(b"OD\x01"[:])
  output.write_byte(
    match value.kind {
      Hello => b'\x00'
      Sync => b'\x01'
      Update => b'\x02'
      Ack => b'\x03'
      Broadcast => b'\x04'
      Ping => b'\x05'
      Pong => b'\x06'
      Awareness => b'\x07'
      Presence => b'\x08'
    },
  )
  for
    number in [
      value.sequence,
      value.revision,
      value.vector.length(),
      @utf8.encode(value.updated_at).length(),
    ] {
    output.write_int_be(number)
  }
  output.write_bytesview(value.vector[:])
  output.write_bytesview(@utf8.encode(value.updated_at)[:])
  output.write_bytesview(value.update[:])
  output.to_bytes()
}

///|
pub fn decode(bytes : Bytes) -> Result[Packet, String] {
  if bytes.length() < 20 ||
    bytes.length() > max_packet ||
    bytes[0] != b'O' ||
    bytes[1] != b'D' ||
    bytes[2] != b'\x01' {
    return Err("Invalid collaboration envelope")
  }
  let kind = match bytes[3].to_int() {
    0 => Hello
    1 => Sync
    2 => Update
    3 => Ack
    4 => Broadcast
    5 => Ping
    6 => Pong
    7 => Awareness
    8 => Presence
    _ => return Err("Unknown collaboration message")
  }
  fn number(offset : Int32) -> Int32 {
    let mut n = 0
    for i in offset..<(offset + 4) {
      if i == offset && bytes[i].to_int() > 127 {
        return -1
      }
      n = n * 256 + bytes[i].to_int()
    }
    n
  }
  let sequence = number(4)
  let revision = number(8)
  let vector_length = number(12)
  let time_length = number(16)
  if sequence < 0 ||
    revision < 0 ||
    vector_length < 0 ||
    vector_length > 65536 ||
    time_length < 0 ||
    time_length > 256 ||
    vector_length + time_length > bytes.length() - 20 {
    return Err("Invalid collaboration lengths")
  }
  let end_vector = 20 + vector_length
  let end_time = end_vector + time_length
  let updated_at = @utf8.decode(bytes[end_vector:end_time].to_owned()) catch {
    _ => return Err("Invalid timestamp")
  }
  Ok({
    kind,
    sequence,
    revision,
    updated_at,
    vector: bytes[20:end_vector].to_owned(),
    update: bytes[end_time:].to_owned(),
  })
}

///|
pub extend Kind with Eq::{equal, not_equal}

///|
pub extend Packet with Eq::{equal, not_equal}
