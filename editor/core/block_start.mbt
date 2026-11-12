///|
/// Lift only this leaf from its innermost quote, preserving quoted neighbors.
fn exit_quote_block(state : State, block : String) -> State {
  let doc = state.current.document
  guard doc.quote_paths()[block].last() is Some(quote) else { return state }
  let (suffix, next_id) = fresh_id(doc, state.next_id, state.prefix)
  fn walk(blocks : Array[Block]) -> Array[Block] {
    let out = []
    for item in blocks {
      match item {
        Quote(id, children) if id == quote => {
          let mut before = true
          let left = []
          let right = []
          let lifted = []
          for child in children {
            if child is Text(id, _, _) && id == block {
              before = false
              lifted.push(child)
            } else if before {
              left.push(child)
            } else {
              right.push(child)
            }
          }
          if !left.is_empty() {
            out.push(Quote(id, left))
          }
          out.append(lifted)
          if !right.is_empty() {
            out.push(Quote(if left.is_empty() { id } else { suffix }, right))
          }
        }
        Quote(id, children) => out.push(Quote(id, walk(children)))
        _ => out.push(item)
      }
    }
    out
  }
  let document : Document = { blocks: walk(doc.blocks), }
  record(
    state,
    { ..state.current, document, },
    next_id,
    path_operations(doc, document),
  )
}
