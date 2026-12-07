///|
/// Ephemeral state has no relationship to document revisions or save sequence.
#derive(Eq, ToJson, FromJson)
pub(all) struct Cursor {
  anchor : String
  focus : String
}

///|
#derive(Eq, ToJson, FromJson)
pub(all) struct Member {
  peer_id : Int32
  user_id : String
  name : String
  color : Int32
  cursor : Cursor
}

///|
#derive(Eq, ToJson, FromJson)
pub(all) struct Roster {
  self_id : Int32
  members : Array[Member]
  contributors_version : Int32?
}

///|
pub fn member_color(id : String) -> Int32 {
  let mut color = 0
  for ch in id {
    color = (color * 31 + ch.to_int()) % 6
  }
  color
}

///|
pub fn encode_cursor(cursor : Cursor) -> Bytes {
  @utf8.encode(cursor.to_json().stringify())
}

///|
pub fn decode_cursor(bytes : Bytes) -> Result[Cursor, String] {
  if bytes.length() > 1024 {
    return Err("Presence payload is too large")
  }
  try {
    let cursor : Cursor = @json.from_json(@json.parse(@utf8.decode(bytes)))
    if cursor.anchor.length() > 172 ||
      cursor.focus.length() > 172 ||
      cursor.anchor.is_empty() != cursor.focus.is_empty() {
      return Err("Invalid presence cursor")
    }
    Ok(cursor)
  } catch {
    _ => Err("Invalid presence cursor")
  }
}

///|
pub fn encode_roster(roster : Roster) -> Bytes {
  @utf8.encode(roster.to_json().stringify())
}

///|
pub fn decode_roster(bytes : Bytes) -> Result[Roster, String] {
  if bytes.length() > 131072 {
    return Err("Presence roster is too large")
  }
  try {
    let roster : Roster = @json.from_json(@json.parse(@utf8.decode(bytes)))
    if roster.self_id < 1 ||
      roster.members.length() > 64 ||
      roster.contributors_version.unwrap_or(0) < 0 {
      return Err("Invalid roster")
    }
    let seen : Set[Int32] = Set([])
    for entry in roster.members {
      if entry.peer_id < 1 ||
        seen.contains(entry.peer_id) ||
        entry.user_id.is_empty() ||
        entry.name.length() > 120 ||
        entry.color < 0 ||
        entry.color >= 6 ||
        decode_cursor(encode_cursor(entry.cursor)) is Err(_) {
        return Err("Invalid roster member")
      }
      seen.insert(entry.peer_id)
    }
    Ok(roster)
  } catch {
    _ => Err("Invalid presence roster")
  }
}

///|
pub extend Cursor with Eq::{equal, not_equal}

///|
pub extend Cursor with ToJson::{to_json}

///|
pub extend Cursor with FromJson::{from_json}

///|
pub extend Member with Eq::{equal, not_equal}

///|
pub extend Member with ToJson::{to_json}

///|
pub extend Member with FromJson::{from_json}

///|
pub extend Roster with Eq::{equal, not_equal}

///|
pub extend Roster with ToJson::{to_json}

///|
pub extend Roster with FromJson::{from_json}
