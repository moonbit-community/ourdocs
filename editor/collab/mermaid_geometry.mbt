///|
fn mermaid_size(width : Int64, height : Int64) -> (Int32, Int32)? {
  if width > 0L && height > 0L && width <= 1000000L && height <= 1000000L {
    Some((width.to_int(), height.to_int()))
  } else {
    None
  }
}

///|
fn Store::mermaid_sizes(self : Store) -> Map[String, (Int32, Int32)] {
  let sizes : Map[String, (Int32, Int32)] = Map([])
  for (block, value) in self.mermaid_geometry.entries() {
    if value is @yrs.Value(Array([String(_), Integer(width), Integer(height)])) &&
      mermaid_size(width, height) is Some(size) {
      sizes[block] = size
    }
  }
  sizes
}

///|
/// Share the most recently measured geometry separately from the editable text
/// and undo history. Keep the previous size available while new source renders.
/// Return whether the existing saved size already matches the rendered source.
pub fn Session::record_mermaid_geometry(
  self : Session,
  block : String,
  source : String,
  width : Int32,
  height : Int32,
) -> Bool {
  guard !self.disposed &&
    mermaid_size(width.to_int64(), height.to_int64()) is Some(_) &&
    self.state.snapshot().document.block(block) is Some(Text(_, kind, runs)) &&
    kind.code_language() == Some("mermaid") &&
    runs.map(run => run.text).join("") == source else {
    return false
  }
  let digest = @crypto.bytes_to_hex_string(@crypto.sha256(@utf8.encode(source)))
  // Different browser fonts can yield different measurements for one revision.
  // Once that revision has a valid size, avoid writing it back on every open.
  if self.store.mermaid_geometry.get(block)
    is Some(Value(Array([String(previous), Integer(width), Integer(height)]))) &&
    previous == digest &&
    mermaid_size(width, height) is Some(_) {
    return true
  }
  if self.state.is_read_only() || self.state.is_composing() {
    return false
  }
  try! self.store.doc.transact(
    _ => {
      self.store.mermaid_geometry.insert(
        block,
        Array([
          String(digest),
          Integer(width.to_int64()),
          Integer(height.to_int64()),
        ]),
      )
    },
    origin=b"mermaid-geometry",
  )
  self.publish()
  false
}
