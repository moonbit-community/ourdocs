///|
fn Snapshot::text_move_range(self : Snapshot) -> (Int32, Int32, Array[Leaf])? {
  let (start, end) = selected_bounds(self)
  guard end > start && end - start <= clipboard_limit else { return None }
  let leaves = self.document
    .leaves()
    .filter(leaf => {
      leaf.start <= end && leaf.start + leaf.text.length() >= start
    })
  guard leaves.length() <= 10000 && leaves.get(0) is Some(first) else {
    return None
  }
  let paths = self.document.quote_paths()
  let scope = paths[first.id]
  let source_code = first.kind.is_code()
  guard !(source_code && leaves.length() > 1) &&
    leaves.all(leaf => {
      !leaf.kind.is_atomic() &&
      leaf.kind.is_code() == source_code &&
      paths[leaf.id] == scope
    }) else {
    return None
  }
  Some((start, end, leaves))
}

///|
pub fn Snapshot::can_move_text(self : Snapshot) -> Bool {
  self.text_move_range() is Some(_)
}

///|
/// Text moves retain marks and are confined to one source editing scope.
pub fn Snapshot::text_move_fragment(self : Snapshot) -> Fragment? {
  guard self.text_move_range() is Some((start, end, leaves)) else {
    return None
  }
  Some({
    version: 1,
    blocks: leaves.mapi((index, leaf) => {
      Text(
        "move:\{index}",
        leaf.kind,
        slice_runs(
          leaf.runs,
          (start - leaf.start).max(0),
          (end - leaf.start).min(leaf.text.length()),
        ),
      )
    }),
    open_start: true,
    open_end: true,
  })
}

///|
fn move_text(state : State, from : Int32, to : Int32, target : Int32) -> State {
  if state.composing {
    return state
  }
  let snapshot = state.current
  let doc = snapshot.document
  let text = doc.plain_text()
  guard target >= 0 && target <= text.length() else { return state }
  let source = select(snapshot, from, to)
  let (start, end) = selected_bounds(source)
  let point = snap_selection_point(doc, doc.point_at(target), 0)
  let target = doc.offset_of(point)
  guard (target < start || target > end) &&
    source.text_move_fragment() is Some(fragment) &&
    doc.block(point.block) is Some(Text(_, kind, _)) &&
    !kind.is_atomic() &&
    fragment.blocks[0] is Text(_, source_kind, _) &&
    kind.is_code() == source_kind.is_code() else {
    return state
  }
  let removed = replace_text({ ..state, current: source, }, start, end, "")
  guard !removed.operations.is_empty() else { return state }
  let at = if target > end { target - (end - start) } else { target }
  let moved = paste_fragment(
    { ..removed, current: select(removed.current, at, at), },
    fragment,
    allow_mentions=true,
  )
  // Only publish when the resulting text matches the full move.
  let remainder = text[:start].to_owned() + text[end:].to_owned()
  let expected = remainder[:at].to_owned() +
    text[start:end].to_owned() +
    remainder[at:].to_owned()
  guard !moved.operations.is_empty() &&
    moved.current.document.plain_text() == expected else {
    return state
  }
  { ..moved, operations: [..removed.operations, ..moved.operations], }
}
