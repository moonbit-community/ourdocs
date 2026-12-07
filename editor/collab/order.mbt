///|
priv struct CellPlacement {
  table : String
  cell : String
  reference : String
}

///|
struct OrderReplay {
  physical : Array[String]
  ids : Array[String]
  cells : Map[String, CellPlacement]
}

///|
priv struct OrderNode {
  id : String
  mut previous : Int32?
  mut next : Int32?
}

///|
priv struct OrderList {
  nodes : Map[String, Array[Int32]]
  items : Array[OrderNode]
  mut first : Int32?
  mut last : Int32?
}

///|
fn OrderList::insert_after(
  self : OrderList,
  anchor : Int32?,
  id : String,
) -> Int32 {
  let next = match anchor {
    Some(node) => self.items[node].next
    None => self.first
  }
  let node = self.items.length()
  self.items.push({ id, previous: anchor, next, })
  if anchor is Some(previous) {
    self.items[previous].next = Some(node)
  } else {
    self.first = Some(node)
  }
  if next is Some(next) {
    self.items[next].previous = Some(node)
  } else {
    self.last = Some(node)
  }
  self.nodes.get_or_init(id, () => []).push(node)
  node
}

///|
fn OrderList::detach(self : OrderList, index : Int32) -> Unit {
  let node = self.items[index]
  if node.previous is Some(previous) {
    self.items[previous].next = node.next
  } else {
    self.first = node.next
  }
  if node.next is Some(next) {
    self.items[next].previous = node.previous
  } else {
    self.last = node.previous
  }
}

///|
fn OrderList::find(self : OrderList, id : String) -> Int32? {
  self.nodes.get(id).bind(nodes => nodes.get(0))
}

///|
fn OrderList::apply_move(
  self : OrderList,
  target : String,
  group : Array[String],
  after : Bool,
) -> Unit {
  if !self.nodes.contains(target) {
    self.insert_after(self.last, target) |> ignore
  }
  for id in group {
    if self.nodes.get(id) is Some(nodes) {
      for node in nodes {
        self.detach(node)
      }
      self.nodes.remove(id)
    }
  }
  let mut anchor = match self.find(target) {
    Some(node) => if after { Some(node) } else { self.items[node].previous }
    None => None
  }
  for id in group {
    anchor = Some(self.insert_after(anchor, id))
  }
}

///|
fn replay_block_order(store : Store, physical : Array[String]) -> OrderReplay {
  if store.order_replay is Some(replay) && replay.physical == physical {
    return replay
  }
  let order : OrderList = {
    nodes: Map([]),
    items: [],
    first: None,
    last: None,
  }
  let events = store.order.to_array()
  for event in events {
    if event is Value(Array(base)) {
      for value in base {
        if value is String(id) && !order.nodes.contains(id) {
          order.insert_after(order.last, id) |> ignore
        }
      }
    }
  }
  // New physical leaves remain visible even before their ordering delta arrives.
  let mut anchor : Int32? = None
  let mut previous : String? = None
  for id in physical {
    if order.nodes.contains(id) {
      previous = Some(id)
    } else {
      if previous is Some(previous_id) {
        anchor = order.find(previous_id)
      }
      anchor = Some(order.insert_after(anchor, id))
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
      order.apply_move(
        target,
        if group.is_empty() {
          [source]
        } else {
          group
        },
        after,
      )
    }
  }
  let visible = Set::from_array(physical)
  let ids = []
  let mut cursor = order.first
  while cursor is Some(index) {
    let node = order.items[index]
    if visible.contains(node.id) {
      ids.push(node.id)
    }
    cursor = node.next
  }
  let replay = { physical, ids, cells: cell_placements, }
  store.order_replay = Some(replay)
  replay
}

///|
/// Moving a leaf never reinserts its characters. Replay only when the order
/// intentions or marker IDs change, then project the current text and paths.
fn ordered_entries(store : Store, physical? : Array[Entry]) -> Array[Entry] {
  let physical = physical.unwrap_or_else(() => entries(store))
  if physical.length() < 2 {
    return physical
  }
  let replay = replay_block_order(store, physical.map(item => item.id))
  let by_id : Map[String, Entry] = Map([])
  for item in physical {
    if !by_id.contains(item.id) {
      by_id[item.id] = item
    }
  }
  let mut ordered = replay.ids.map(id => by_id[id])
  for _, placement in replay.cells {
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
    emitted.insert(item.id)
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
  append_order_move(store, ids[0], group, target, after, cell_placement?)
}

///|
fn append_order_move(
  store : Store,
  id : String,
  group : Array[String],
  target : String,
  after : Bool,
  cell_placement? : (String, String),
) -> Unit {
  store.order_replay = None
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
fn replace_range_with_text(
  store : Store,
  left : @core.Point,
  right : @core.Point,
  parts : Array[String],
  marks : Array[@core.Mark],
  ids : Array[String],
  projection? : BlockProjection,
) -> Unit {
  let projection = projection.unwrap_or_else(() => project_blocks(store))
  let first = projection.ordered
    .iter()
    .find_first(item => item.id == left.block)
  guard first is Some(first) else { return }
  let rich : Array[@core.RichPart] = parts.mapi((index, text) => {
    runs: if text.is_empty() {
      []
    } else {
      [{ text, marks, }]
    },
    marker: if index == 0 {
      None
    } else {
      Some((ids[index - 1], first.kind.continuation_kind(), first.path))
    },
  })
  replace_ordered_range(store, left, right, rich, projection~)
}

///|
fn replace_ordered_range(
  store : Store,
  left : @core.Point,
  right : @core.Point,
  parts : Array[@core.RichPart],
  projection? : BlockProjection,
) -> Unit {
  let projection = projection.unwrap_or_else(() => project_blocks(store))
  let { physical, ordered, } = projection
  // There is no suffix to route when a replacement covers the complete body.
  // Leave the first marker as the anchor for concurrent text, and tombstone
  // the rest in one range so future splits need not reparent empty fragments.
  if store.tables.length() == 0 &&
    physical.get(0) is Some(head) &&
    ordered.get(0) is Some(first) &&
    ordered.last() is Some(last) &&
    head.id == first.id &&
    left.block == first.id &&
    left.offset == 0 &&
    right.block == last.id &&
    !last.kind.is_atomic() &&
    right.offset ==
    last.runs.fold(init=0, (size, run) => size + run.text.length()) &&
    left != right {
    let start = head.marker + 1
    store.text.remove_range(start, store.text.length() - start)
    insert_range_parts(store.text, start, parts)
    if store.order.length() > 0 {
      let ids = parts.filter_map(part => part.marker.map(marker => marker.0))
      if ids is [first_id, ..] {
        append_order_move(store, first_id, ids, head.id, true)
      }
    }
    return
  }
  if !uses_ordered_ranges(store, physical~) {
    replace_physical_range(store, left, right, parts, projection)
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
  let donors = logical[1:]
    .iter()
    .flat_map(item => item.0.pieces.iter().map(piece => piece.marker))
    .to_array()
  format_markers(store.text, donors, [("merge-parent", String(first.id))])
  deletions.sort_by((a, b) => b.0.compare(a.0))
  for (at, length) in deletions {
    store.text.remove_range(at, length)
  }
  let cursor = if left == right {
    raw_offset(store, left, ordered~)
  } else {
    raw_offset(store, left)
  }
  insert_range_parts(store.text, cursor, parts)
  let ids = parts.filter_map(part => part.marker.map(marker => marker.0))
  if ids is [first_id, ..] {
    // The inserted blocks are all fresh markers in clipboard order.
    append_order_move(store, first_id, ids, left.block, true)
    if tail.is_empty() {
      return
    }
    let previous = ids.last().unwrap()
    let physical = entries(store)
    let by_id = Map::from_array(physical.rev().map(item => (item.id, item)))
    let suffix = tail.filter_map(id => by_id.get(id))
    if suffix is [first_suffix, ..] {
      append_order_move(
        store,
        first_suffix.id,
        suffix.map(item => item.id),
        previous,
        true,
      )
      let offsets = suffix.map(item => item.marker)
      format_markers(store.text, offsets, [("merge-parent", String(previous))])
    }
  }
}

///|
fn format_markers(
  text : @yrs.Text,
  offsets : Array[Int32],
  attributes : ReadOnlyArray[(String, @yrs.Any)],
) -> Unit {
  offsets.sort()
  let delta : Array[@yrs.TextDelta] = []
  let mut cursor = 0
  for offset in offsets {
    if offset >= cursor {
      delta.push(@yrs.DeltaOf::retain(offset - cursor))
      delta.push(Retain(1, attributes))
      cursor = offset + 1
    }
  }
  if !delta.is_empty() {
    text.apply_delta(delta)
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
  parts : Array[@core.RichPart],
  projection : BlockProjection,
) -> Unit {
  let { physical, ordered, } = projection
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
  insert_range_parts(store.text, start, parts)
}

///|
fn insert_range_parts(
  text : @yrs.Text,
  start : Int32,
  parts : Array[@core.RichPart],
) -> Unit {
  if parts is [{ marker: None, runs: [run], }] {
    if !run.text.is_empty() {
      text.insert_with_attributes(start, run.text, inline_attributes(run.marks))
    }
    return
  }
  // A multiline edit walks the physical text once, including its tombstones.
  let delta = [@yrs.DeltaOf::retain(start)]
  for part in parts {
    if part.marker is Some((id, kind, path)) {
      delta.push(
        @yrs.DeltaOf::insert_with(
          Value(Object([("block", String(id))])),
          ReadOnlyArray::from_array(marker_attributes(kind, path)[:]),
        ),
      )
    }
    for run in part.runs {
      if !run.text.is_empty() {
        delta.push(
          @yrs.DeltaOf::insert_with(
            Value(String(run.text)),
            ReadOnlyArray::from_array(inline_attributes(run.marks)[:]),
          ),
        )
      }
    }
  }
  if delta.length() > 1 {
    text.apply_delta(delta)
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
  let owners : Map[String, String] = Map([])
  fn owner(item : Entry) -> String {
    let mut item = item
    let chain : Array[String] = []
    let visited : Set[String] = Set([])
    let root = while true {
      if owners.get(item.id) is Some(root) {
        break root
      }
      if visited.contains(item.id) {
        // Preserve the historical cycle rule for this starting marker.
        chain.sort()
        return chain[0]
      }
      chain.push(item.id)
      visited.insert(item.id)
      guard item.parent is Some(parent) && by_id.get(parent) is Some(parent) else {
        break item.id
      }
      item = parent
    } nobreak {
      item.id
    }
    for id in chain {
      owners[id] = root
    }
    root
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
