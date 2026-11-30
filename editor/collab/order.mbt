///|
priv struct CellPlacement {
  table : String
  cell : String
  reference : String
}

///|
/// Ordering is a separate CRDT sequence of intentions. Moving a leaf never
/// deletes/reinserts its characters, so concurrent text edits and sticky indices
/// continue to address the same shared items. Replay order is deterministic.
fn ordered_entries(store : Store, physical? : Array[Entry]) -> Array[Entry] {
  let physical = physical.unwrap_or_else(() => entries(store))
  let ids : Array[String] = []
  let known : Set[String] = Set([])
  let events = store.order.to_array()
  for event in events {
    if event is Value(Array(base)) {
      for value in base {
        if value is String(id) && !known.contains(id) {
          ids.push(id)
          known.add(id)
        }
      }
    }
  }
  // New physical leaves remain visible even before their ordering delta arrives.
  let mut at = 0
  let mut previous : String? = None
  for item in physical {
    if known.contains(item.id) {
      previous = Some(item.id)
    } else {
      if previous is Some(previous_id) {
        at = ids
          .search_by(id => id == previous_id)
          .map_or(ids.length(), index => index + 1)
      }
      ids.insert(at, item.id)
      known.add(item.id)
      at += 1
      previous = None
    }
  }
  let cell_placements : Map[String, CellPlacement] = Map([])
  for event in events {
    if event is Value(Object(fields)) {
      let mut source = ""
      let mut target = ""
      let mut group : Array[String] = []
      let mut after = false
      let mut table = ""
      let mut cell = ""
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
          ("table", String(id)) => table = id
          ("cell", String(id)) => cell = id
          _ => ()
        }
      }
      if source.is_empty() || target.is_empty() || source == target {
        continue
      }
      if !table.is_empty() && !cell.is_empty() {
        cell_placements[cell] = { table, cell, reference: target, }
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
  let by_id : Map[String, Entry] = Map([])
  for item in physical {
    if !by_id.contains(item.id) {
      by_id[item.id] = item
    }
  }
  let mut ordered = ids.iter().filter_map(id => by_id.get(id)).to_array()
  for _, placement in cell_placements {
    ordered = place_table_cell(ordered, placement)
  }
  place_list_content(merge_fragments(ordered))
}

///|
/// Content follows its owner through list splits and concurrent block moves.
fn place_list_content(ordered : Array[Entry]) -> Array[Entry] {
  if !ordered.any(item => {
      item.path.any(id => @core.list_content_owner(id) is Some(_))
    }) {
    return ordered
  }
  let ids = Set::from_array(ordered.map(item => item.id))
  let attached : Map[String, Array[(Entry, Int32)]] = Map([])
  let roots : Array[Entry] = []
  for item in ordered {
    let mut owner : (String, Int32)? = None
    for index, id in item.path {
      if @core.list_content_owner(id) is Some(key) &&
        ids.contains(key) &&
        key != item.id {
        owner = Some((key, index))
      }
    }
    if owner is Some((key, index)) {
      if !attached.contains(key) {
        attached[key] = []
      }
      attached[key].push((item, index))
    } else {
      roots.push(item)
    }
  }
  if attached.is_empty() {
    return ordered
  }
  let result : Array[Entry] = []
  let emitted : Set[String] = Set([])
  fn append(item : Entry) {
    if emitted.contains(item.id) {
      return
    }
    emitted.add(item.id)
    result.push(item)
    if attached.get(item.id) is Some(children) {
      for (child, index) in children {
        let start = if item.kind.is_list() { index } else { index + 1 }
        append({ ..child, path: [..item.path, ..child.path[start:]], })
      }
    }
  }
  for item in roots {
    append(item)
  }
  for item in ordered {
    append(item)
  }
  result
}

///|
/// A table move can be concurrent with a cell's first marker. Keep the entire
/// cell with its table after replay, including its descendants in cell order.
fn place_table_cell(
  ordered : Array[Entry],
  placement : CellPlacement,
) -> Array[Entry] {
  guard ordered.iter().find_first(item => item.id == placement.reference)
    is Some(reference) &&
    reference.path.search(placement.table) is Some(depth) &&
    depth + 1 < reference.path.length() &&
    reference.path[depth + 1] != placement.cell else {
    return ordered
  }
  let parent = reference.path[:depth]
  let siblings : Array[Entry] = []
  let cell : Array[Entry] = []
  let mut at = 0
  for item in ordered {
    if item.path.search(placement.table) is Some(index) &&
      index + 1 < item.path.length() &&
      item.path[index + 1] == placement.cell {
      cell.push({ ..item, path: [..parent, ..item.path[index:]], })
    } else {
      siblings.push(item)
      if item.id == reference.id {
        at = siblings.length()
      }
    }
  }
  [..siblings[:at], ..cell, ..siblings[at:]]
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
/// A removed marker can change the replay position of entries that were
/// initially placed next to it in physical order. Keep the surviving order.
fn preserve_order_after_removal(
  store : Store,
  before : Array[Entry],
  removed : String,
) -> Unit {
  let mut actual = ordered_entries(store).map(item => item.id)
  let surviving = Set::from_array(actual)
  let expected = before
    .filter(item => item.id != removed && surviving.contains(item.id))
    .map(item => item.id)
  if expected.length() != actual.length() {
    return
  }
  for index, id in expected {
    if actual[index] != id {
      record_move(store, id, actual[index], false)
      actual = ordered_entries(store).map(item => item.id)
    }
  }
}

///|
/// A container owns its dormant cells as well as currently visible leaves.
/// Rebase and move the complete historical subtree in the same transaction so
/// deleted-axis markers cannot pin its projection to an earlier parent.
fn record_structural_move(
  store : Store,
  containers : Array[String],
  visible : Array[String],
  target : String,
  after : Bool,
  parent : Array[String],
) -> Unit {
  let items = ordered_entries(store).filter(item => {
    visible.contains(item.id) || item.path.any(id => containers.contains(id))
  })
  record_group_move(store, items.map(item => item.id), target, after)
  for item in entries(store) {
    if item.path.search_by(id => containers.contains(id)) is Some(index) {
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
  cell_placement? : (String, String),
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
  let fields : Array[(String, @yrs.Any)] = [
    ("source", String(id)),
    ("target", String(target)),
    ("after", Bool(after)),
    (
      "group",
      Array(ReadOnlyArray::from_array(group.map(id => @yrs.String(id))[:])),
    ),
  ]
  if cell_placement is Some((table, cell)) {
    fields.push(("table", String(table)))
    fields.push(("cell", String(cell)))
  }
  store.order.push_back(Value(Object(ReadOnlyArray::from_array(fields[:]))))
  |> ignore
}

///|
fn logical_spans(
  store : Store,
  left : @core.Point,
  right : @core.Point,
  ordered? : Array[Entry],
) -> Array[(Entry, Int32, Int32)] {
  let result = []
  let mut selected = false
  for item in ordered.unwrap_or_else(() => ordered_entries(store)) {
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
  projection? : BlockProjection,
) -> Unit {
  let projection = projection.unwrap_or_else(() => project_blocks(store))
  let { physical, ordered, } = projection
  if !uses_ordered_ranges(store, physical~) {
    replace_physical_range(store, left, right, parts, marks, ids, projection)
    return
  }
  let logical = logical_spans(store, left, right, ordered~)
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
  let spans = piece_spans(logical)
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
  let mut cursor = if left == right {
    raw_offset(store, left, ordered~)
  } else {
    raw_offset(store, left)
  }
  let mut previous = left.block
  for i, part in parts {
    if i > 0 {
      let id = ids[i - 1]
      put_marker(
        store.text,
        cursor,
        id,
        first.kind.continuation_kind(),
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
fn uses_ordered_ranges(store : Store, physical? : Array[Entry]) -> Bool {
  // A remote join can survive undoing the first move (including its basis).
  // Fragment ownership still requires logical ranges when that log is empty.
  store.order.length() > 0 ||
  physical
  .unwrap_or_else(() => entries(store))
  .any(item => {
    item.parent is Some(_) ||
    item.path.any(id => @core.list_content_owner(id) is Some(_))
  })
}

///|
fn replace_physical_range(
  store : Store,
  left : @core.Point,
  right : @core.Point,
  parts : Array[String],
  marks : Array[@core.Mark],
  ids : Array[String],
  projection : BlockProjection,
) -> Unit {
  let { physical, ordered, } = projection
  let first = physical.iter().find_first(item => item.id == left.block).unwrap()
  let start = raw_offset(store, left, ordered~)
  let right_item = physical
    .iter()
    .find_first(item => item.id == right.block)
    .unwrap()
  let end = raw_offset(store, right, ordered~) +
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
        first.kind.continuation_kind(),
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
  if !items.any(item => item.parent is Some(_)) {
    return items
  }
  let by_id : Map[String, Entry] = Map([])
  for item in items {
    if !by_id.contains(item.id) {
      by_id[item.id] = item
    }
  }
  fn owner(item : Entry) -> String {
    let mut item = item
    let seen : Array[String] = []
    while true {
      if seen.contains(item.id) {
        seen.sort()
        return seen[0]
      }
      seen.push(item.id)
      guard item.parent is Some(parent) && by_id.get(parent) is Some(parent) else {
        return item.id
      }
      item = parent
    } nobreak {
      item.id
    }
  }
  let roots : Array[Entry] = []
  let suffixes : Map[String, Array[Entry]] = Map([])
  for item in items {
    let root = owner(by_id[item.id])
    if item.id == root {
      roots.push(item)
    } else if suffixes.get(root) is Some(group) {
      group.push(item)
    } else {
      suffixes[root] = [item]
    }
  }
  roots.map(canonical => {
    guard suffixes.get(canonical.id) is Some(fragments) else {
      return canonical
    }
    // The owning marker is always the prefix. A concurrent undo of ordering
    // can put a suffix marker physically before it, but cannot make that
    // suffix the logical prefix or move the owner inside its own tail.
    let pieces = fragments.fold(init=canonical.pieces.copy(), (out, item) => {
      out.append(item.pieces)
      out
    })
    {
      ..canonical,
      runs: pieces.fold(init=[], (out, piece) => {
        out.append(piece.runs)
        out
      }),
      pieces,
    }
  })
}

///|
fn piece_spans(
  logical : Array[(Entry, Int32, Int32)],
) -> Array[(Piece, Int32, Int32)] {
  let result = []
  for (item, from, to) in logical {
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
