///|
/// Ordering is a separate CRDT sequence of intentions. Moving a leaf never
/// deletes/reinserts its characters, so concurrent text edits and sticky indices
/// continue to address the same shared items. Replay order is deterministic.
fn ordered_entries(store : Store) -> Array[Entry] {
  let physical = entries(store)
  let ids : Array[String] = []
  let events = store.order.to_array()
  for event in events {
    if event is Value(Array(base)) {
      for value in base {
        if value is String(id) && !ids.contains(id) {
          ids.push(id)
        }
      }
    }
  }
  // New physical leaves remain visible even before their ordering delta arrives.
  let mut previous : String? = None
  for item in physical {
    if !ids.contains(item.id) {
      let index = if previous is Some(previous) {
        ids.filter(id => id != previous).length()
      } else {
        0
      }
      let mut at = index
      for i, id in ids {
        if previous == Some(id) {
          at = i + 1
          break
        }
      }
      ids.insert(at.min(ids.length()), item.id)
    }
    previous = Some(item.id)
  }
  for event in events {
    if event is Value(Object(fields)) {
      let mut source = ""
      let mut target = ""
      let mut group : Array[String] = []
      let mut after = false
      for (key, value) in fields {
        match (key, value) {
          ("source", String(id)) => source = id
          ("target", String(id)) => target = id
          ("group", Array(values)) =>
            group = values
              .iter()
              .filter_map(value => {
                match value {
                  String(id) => Some(id)
                  _ => None
                }
              })
              .to_array()
          ("after", Bool(value)) => after = value
          _ => ()
        }
      }
      if source.is_empty() || target.is_empty() || source == target {
        continue
      }
      if !ids.contains(target) {
        ids.push(target)
      }
      if group.is_empty() {
        group = [source]
      }
      let next = ids.filter(id => !group.contains(id))
      ids.clear()
      ids.append(next)
      let mut at = 0
      for i, id in ids {
        if id == target {
          at = i + (if after { 1 } else { 0 })
          break
        }
      }
      for i, id in group {
        ids.insert(at + i, id)
      }
    }
  }
  merge_fragments(
    ids
    .iter()
    .filter_map(id => physical.iter().find_first(item => item.id == id))
    .to_array(),
  )
}

///|
fn record_move(
  store : Store,
  id : String,
  target : String,
  after : Bool,
) -> Unit {
  record_group_move(store, [id], target, after)
}

///|
/// A container owns its dormant cells as well as currently visible leaves.
/// Rebase and move the complete historical subtree in the same transaction so
/// deleted-axis markers cannot pin its projection to an earlier parent.
fn record_container_move(
  store : Store,
  container : String,
  visible : Array[String],
  target : String,
  after : Bool,
  parent : Array[String],
) -> Unit {
  let items = ordered_entries(store).filter(item => {
    item.path.contains(container) || visible.contains(item.id)
  })
  record_group_move(store, items.map(item => item.id), target, after)
  for item in entries(store) {
    if item.path.search(container) is Some(index) {
      let path = [..parent, ..item.path[index:]]
      apply_operation(store, SetQuotePath(item.id, path))
    }
  }
}

///|
fn record_group_move(
  store : Store,
  ids : Array[String],
  target : String,
  after : Bool,
) -> Unit {
  if ids.is_empty() || ids.contains(target) {
    return
  }
  let id = ids[0]
  if store.order.length() == 0 {
    store.order.push_back(
      Value(
        Array(
          ReadOnlyArray::from_array(
            entries(store).map(item => @yrs.String(item.id))[:],
          ),
        ),
      ),
    )
    |> ignore
  }
  let logical = ordered_entries(store)
  let group : Array[String] = []
  for id in ids {
    group.append(
      logical
      .iter()
      .find_first(item => item.id == id)
      .map(item => item.pieces.map(piece => piece.id))
      .unwrap_or([id]),
    )
  }
  // Canonical IDs determine visible block positions. Suffix fragments may be
  // nonadjacent after concurrent edits/undo, so targeting a suffix instead of
  // its owner could place a duplicate or moved block on the wrong side.
  store.order.push_back(
    Value(
      Object([
        ("source", String(id)),
        ("target", String(target)),
        ("after", Bool(after)),
        (
          "group",
          Array(ReadOnlyArray::from_array(group.map(id => @yrs.String(id))[:])),
        ),
      ]),
    ),
  )
  |> ignore
}

///|
fn logical_spans(
  store : Store,
  left : @core.Point,
  right : @core.Point,
) -> Array[(Entry, Int32, Int32)] {
  let result = []
  let mut selected = false
  for item in ordered_entries(store) {
    if item.id == left.block {
      selected = true
    }
    if selected {
      result.push(
        (
          item,
          if item.id == left.block {
            left.offset
          } else {
            0
          },
          if item.id == right.block {
            right.offset
          } else {
            item.runs.map(run => run.text).join("").length()
          },
        ),
      )
    }
    if item.id == right.block {
      break
    }
  }
  result
}

///|
fn replace_ordered_range(
  store : Store,
  left : @core.Point,
  right : @core.Point,
  parts : Array[String],
  marks : Array[@core.Mark],
  ids : Array[String],
) -> Unit {
  if !uses_ordered_ranges(store) {
    replace_physical_range(store, left, right, parts, marks, ids)
    return
  }
  let logical = logical_spans(store, left, right)
  if logical.is_empty() {
    return
  }
  let first = logical[0].0
  // A suffix may live physically before the insertion point after a move.
  // Track logical fragments before mutating offsets rather than comparing
  // physical marker positions when a joined block is split again.
  let tail : Array[String] = []
  let mut consumed = 0
  let mut split_piece = false
  for piece in first.pieces {
    let length = piece.runs.map(run => run.text).join("").length()
    if split_piece {
      tail.push(piece.id)
    } else if left.offset <= consumed + length {
      split_piece = true
    }
    consumed += length
  }
  for i, (item, _, _) in logical {
    if i > 0 {
      tail.append(item.pieces.map(piece => piece.id))
    }
  }
  let spans = raw_spans(store, left, right)
  let deletions : Array[(Int32, Int32)] = []
  for (piece, from, to) in spans {
    if to > from {
      deletions.push((piece.marker + 1 + from, to - from))
    }
  }
  // Preserve suffix shared items even across noncontiguous physical ranges.
  for i, (item, _, _) in logical {
    if i > 0 {
      for piece in item.pieces {
        store.text.format(piece.marker, 1, [("merge-parent", String(first.id))])
      }
    }
  }
  deletions.sort_by((a, b) => b.0.compare(a.0))
  for (at, length) in deletions {
    store.text.remove_range(at, length)
  }
  let mut cursor = raw_offset(store, left)
  let mut previous = left.block
  for i, part in parts {
    if i > 0 {
      let id = ids[i - 1]
      put_marker(
        store.text,
        cursor,
        id,
        if first.kind.is_list() {
          first.kind
        } else {
          Paragraph
        },
        first.path,
      )
      cursor += 1
      record_move(store, id, previous, true)
      previous = id
    }
    let text = part
    if !text.is_empty() {
      store.text.insert_with_attributes(cursor, text, inline_attributes(marks))
      cursor += text.length()
    }
  }
  if !ids.is_empty() {
    let physical = entries(store)
    let mut anchor = previous
    for id in tail {
      if physical.iter().find_first(item => item.id == id) is Some(item) {
        record_move(store, item.id, anchor, true)
        store.text.format(item.marker, 1, [("merge-parent", String(previous))])
        anchor = item.id
      }
    }
  }
}

///|
pub fn Session::has_block_order(self : Session) -> Bool {
  uses_ordered_ranges(self.store)
}

///|
fn uses_ordered_ranges(store : Store) -> Bool {
  // A remote join can survive undoing the first move (including its basis).
  // Fragment ownership still requires logical ranges when that log is empty.
  store.order.length() > 0 || entries(store).any(item => item.parent is Some(_))
}

///|
fn replace_physical_range(
  store : Store,
  left : @core.Point,
  right : @core.Point,
  parts : Array[String],
  marks : Array[@core.Mark],
  ids : Array[String],
) -> Unit {
  let first = entries(store).filter(item => item.id == left.block)[0]
  let start = raw_offset(store, left)
  let right_item = entries(store)
    .iter()
    .find_first(item => item.id == right.block)
    .unwrap()
  let end = raw_offset(store, right) +
    (if left.block != right.block &&
      right_item.kind.is_atomic() &&
      right.offset == 0 {
      1
    } else {
      0
    })
  if end > start {
    store.text.remove_range(start, end - start)
  }
  let mut cursor = start
  for index, part in parts {
    if index > 0 {
      put_marker(
        store.text,
        cursor,
        ids[index - 1],
        if first.kind.is_list() {
          first.kind
        } else {
          Paragraph
        },
        first.path,
      )
      cursor += 1
    }
    let text = part
    if !text.is_empty() {
      store.text.insert_with_attributes(cursor, text, inline_attributes(marks))
      cursor += text.length()
    }
  }
}

///|
fn merge_fragments(items : Array[Entry]) -> Array[Entry] {
  fn owner(id : String) -> String {
    let mut id = id
    let seen : Array[String] = []
    while true {
      if seen.contains(id) {
        seen.sort()
        return seen[0]
      }
      seen.push(id)
      let item = items.iter().find_first(item => item.id == id)
      guard item is Some(item) &&
        item.parent is Some(parent) &&
        items.any(item => item.id == parent) else {
        return id
      }
      id = parent
    } nobreak {
      id
    }
  }
  let result : Array[Entry] = []
  for item in items {
    let root = owner(item.id)
    if item.id != root {
      continue
    }
    let canonical = item
    // The owning marker is always the prefix. A concurrent undo of ordering
    // can put a suffix marker physically before it, but cannot make that
    // suffix the logical prefix or move the owner inside its own tail.
    let fragments = [canonical]
    fragments.append(
      items.filter(item => item.id != root && owner(item.id) == root),
    )
    let pieces = fragments.fold(init=[], (out, item) => {
      out.append(item.pieces)
      out
    })
    result.push({
      ..canonical,
      runs: pieces.fold(init=[], (out, piece) => {
        out.append(piece.runs)
        out
      }),
      pieces,
    })
  }
  result
}

///|
fn raw_spans(
  store : Store,
  left : @core.Point,
  right : @core.Point,
) -> Array[(Piece, Int32, Int32)] {
  let result = []
  for (item, from, to) in logical_spans(store, left, right) {
    let mut at = 0
    for piece in item.pieces {
      let length = piece.runs.map(run => run.text).join("").length()
      result.push(
        (piece, (from - at).max(0).min(length), (to - at).max(0).min(length)),
      )
      at += length
    }
  }
  result
}
