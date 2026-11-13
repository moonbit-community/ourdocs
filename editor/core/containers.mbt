///|
/// Content removal must not implicitly remove its editing scope. Structural
/// exits (such as unquoting) deliberately use their own container rules.
fn retain_empty_containers(
  document : Document,
  paragraph : () -> Block,
) -> Document {
  fn walk(blocks : Array[Block]) -> Array[Block] {
    if blocks.is_empty() {
      return [paragraph()]
    }
    blocks.map(block => {
      match block {
        Quote(id, children) => Quote(id, walk(children))
        _ => block
      }
    })
  }
  { blocks: walk(document.blocks), }
}

///|
/// Block boundaries are editable only within one immediate container. A
/// nested container is a separate scope even when its leaf is adjacent.
fn Document::same_editing_scope(
  self : Document,
  left : String,
  right : String,
) -> Bool {
  let paths = self.quote_paths()
  paths.get(left) == paths.get(right)
}

///|
fn Document::editing_scope(self : Document, id : String) -> Array[Block] {
  fn find(blocks : Array[Block]) -> Array[Block]? {
    if blocks.any(block => block is Text(key, _, _) && key == id) {
      return Some(blocks)
    }
    for block in blocks {
      if block is Quote(_, children) && find(children) is Some(scope) {
        return Some(scope)
      }
    }
    None
  }
  find(self.blocks).unwrap_or([])
}
