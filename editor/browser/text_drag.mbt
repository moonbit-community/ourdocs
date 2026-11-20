///|
fn begin_text_move(
  session : @collab.Session,
  id : String,
  start : Int32,
  end : Int32,
) -> ((String, Int32, String) -> Unit)? {
  let { read_only, composing, snapshot, .. } = session.view()
  let doc = snapshot.document
  let a = doc.offset_of(snapshot.selection.anchor)
  let b = doc.offset_of(snapshot.selection.focus)
  guard !read_only &&
    !composing &&
    (a.min(b), a.max(b)) == (start, end) &&
    snapshot.text_move_fragment() is Some(fragment) else {
    return None
  }
  let (anchor, focus) = session.selection_range_anchors(start~, end~)
  Some((block, offset, rendered_text) => {
    let { read_only, composing, snapshot, .. } = session.view()
    guard !read_only &&
      !composing &&
      session.resolve_selection(anchor, focus) is Some(selection) &&
      { ..snapshot, selection, }.text_move_fragment() == Some(fragment) else {
      return
    }
    let document = snapshot.document
    guard document.leaves().iter().find_first(leaf => leaf.id == block)
      is Some(target) &&
      target.text == rendered_text &&
      offset >= 0 &&
      offset <= target.text.length() else {
      return
    }
    session.dispatch(
      MoveText(
        document.offset_of(selection.anchor),
        document.offset_of(selection.focus),
        target.start + offset,
      ),
    )
    sync_bridge(id, wire(session.view()))
  })
}
