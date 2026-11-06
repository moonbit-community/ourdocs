///|
/// Opaque relative positions keep shared-type details outside the editor model.
pub struct Anchors {
  anchor : @yrs.StickyIndex
  focus : @yrs.StickyIndex
}

///|
priv struct Piece {
  id : String
  marker : Int32
  runs : Array[@core.Run]
}

///|
priv struct Entry {
  id : String
  kind : @core.TextKind
  path : Array[String]
  runs : Array[@core.Run]
  marker : Int32
  parent : String?
  pieces : Array[Piece]
}

///|
/// The committed document authority. document() returns a domain projection;
/// submit operations instead of modifying that projection independently.
pub struct Store {
  doc : @yrs.Doc
  text : @yrs.Text
  order : @yrs.ArrayRef
  undo : @yrs.UndoManager[Anchors?]
}

///|
fn kind_value(kind : @core.TextKind) -> @yrs.Any {
  @yrs.Integer(
    match kind {
      Paragraph => 0L
      Heading(level) => level.to_int64()
      BulletedList => 4L
      NumberedList => 5L
    },
  )
}

///|
/// Minimum reader capability for the shared state, including ordered fragments.
pub fn Session::required_schema(self : Session) -> Int32 {
  if entries(self.store).any(item => item.kind.is_list()) {
    3
  } else if self.has_block_order() {
    2
  } else {
    1
  }
}

///|
fn marker_attributes(
  kind : @core.TextKind,
  path : Array[String],
) -> Array[(String, @yrs.Any)] {
  [
    ("block-kind", kind_value(kind)),
    ("merge-parent", Null),
    (
      "quote-path",
      @yrs.Array(
        ReadOnlyArray::from_array(path.map(value => @yrs.String(value))[:]),
      ),
    ),
    ("bold", Null),
    ("italic", Null),
    ("code", Null),
    ("link", Null),
  ]
}

///|
fn inline_attributes(marks : Array[@core.Mark]) -> Array[(String, @yrs.Any)] {
  let attrs : Array[(String, @yrs.Any)] = [
    ("bold", Null),
    ("italic", Null),
    ("code", Null),
    ("link", Null),
    ("block-kind", Null),
    ("quote-path", Null),
    ("merge-parent", Null),
  ]
  for mark in marks {
    attrs.push(
      match mark {
        Bold => ("bold", Bool(true))
        Italic => ("italic", Bool(true))
        Code => ("code", Bool(true))
        Link(url) => ("link", String(url))
      },
    )
  }
  attrs
}

///|
fn marks_of(attrs : ReadOnlyArray[(String, @yrs.Any)]) -> Array[@core.Mark] {
  let marks : Array[@core.Mark] = []
  for (key, value) in attrs {
    match (key, value) {
      ("bold", Bool(true)) => marks.push(Bold)
      ("italic", Bool(true)) => marks.push(Italic)
      ("code", Bool(true)) => marks.push(Code)
      ("link", String(url)) if @core.safe_link(url) => marks.push(Link(url))
      _ => ()
    }
  }
  marks
}

///|
fn entries(store : Store) -> Array[Entry] {
  let output : Array[Entry] = []
  let mut offset = 0
  for chunk in store.text.to_delta() {
    match chunk.insert {
      Value(String(value)) => {
        if output.last() is Some(last) {
          last.runs.push({ text: value, marks: marks_of(chunk.attributes), })
        }
        offset = offset + value.length()
      }
      Value(Object(properties)) => {
        let mut id = ""
        for (key, value) in properties {
          if key == "block" && value is String(value) {
            id = value
          }
        }
        if !id.is_empty() {
          let mut kind : @core.TextKind = Paragraph
          let mut parent : String? = None
          let mut path : Array[String] = []
          for (key, value) in chunk.attributes {
            match (key, value) {
              ("merge-parent", String(id)) => parent = Some(id)
              ("block-kind", Integer(level)) if level >= 1L && level <= 3L =>
                kind = Heading(level.to_int())
              ("block-kind", Integer(4L)) => kind = BulletedList
              ("block-kind", Integer(5L)) => kind = NumberedList
              ("quote-path", Array(values)) =>
                path = values
                  .iter()
                  .filter_map(value => {
                    match value {
                      String(id) => Some(id)
                      _ => None
                    }
                  })
                  .to_array()
              _ => ()
            }
          }
          output.push({
            id,
            kind,
            path,
            runs: [],
            marker: offset,
            parent,
            pieces: [],
          })
        }
        offset = offset + 1
      }
      _ => offset = offset + 1
    }
  }
  for item in output {
    item.pieces.push({ id: item.id, marker: item.marker, runs: item.runs, })
  }
  output
}

///|
/// Contiguous quote paths form containers. Disjoint fragments receive stable
/// derived IDs. Projection repairs never write back to shared state, so peers
/// cannot race by emitting conflicting normalization operations.
fn Store::document(self : Store) -> @core.Document {
  let items = ordered_entries(self)
  if items.is_empty() {
    return @core.Document::empty()
  }
  let used : Set[String] = Set::from_array(items.map(item => item.id))
  fn build(start : Int32, end : Int32, depth : Int32) -> Array[@core.Block] {
    let output : Array[@core.Block] = []
    let mut cursor = start
    while cursor < end {
      let item = items[cursor]
      if item.path.length() <= depth || depth >= 32 {
        output.push(Text(item.id, item.kind, item.runs))
        cursor = cursor + 1
      } else {
        let original = item.path[depth]
        let mut next = cursor + 1
        while next < end &&
              items[next].path.length() > depth &&
              items[next].path[depth] == original {
          next = next + 1
        }
        let mut id = original
        if used.contains(id) {
          id = "\{original}~\{item.id}~\{depth}"
        }
        while used.contains(id) {
          id = id + "~"
        }
        used.add(id)
        output.push(Quote(id, build(cursor, next, depth + 1)))
        cursor = next
      }
    }
    output
  }
  @core.Document::{ blocks: build(0, items.length(), 0), }.copy()
}

///|
fn raw_offset(store : Store, point : @core.Point) -> Int32 {
  for item in ordered_entries(store) {
    if item.id == point.block {
      let mut remaining = point.offset.max(0)
      for piece in item.pieces {
        let length = piece.runs.map(run => run.text).join("").length()
        if remaining <= length {
          return piece.marker + 1 + remaining
        }
        remaining -= length
      }
      let last = item.pieces.last().unwrap()
      return last.marker + 1 + last.runs.map(run => run.text).join("").length()
    }
  }
  store.text.length()
}

///|
fn domain_point(store : Store, raw : Int32) -> @core.Point {
  let physical = entries(store)
  if physical.is_empty() {
    return store.document().point_at(0)
  }
  let mut current = physical[0]
  for item in physical {
    if item.marker < raw {
      current = item
    } else {
      break
    }
  }
  for item in ordered_entries(store) {
    let mut offset = 0
    for piece in item.pieces {
      let length = piece.runs.map(run => run.text).join("").length()
      if piece.id == current.id {
        return {
          block: item.id,
          offset: offset + (raw - piece.marker - 1).max(0).min(length),
        }
      }
      offset += length
    }
  }
  store.document().point_at(0)
}

///|
fn Store::anchors(self : Store, selection : @core.Selection) -> Anchors {
  {
    anchor: self.text
    .sticky_index(raw_offset(self, selection.anchor), assoc=Before)
    .unwrap(),
    focus: self.text
    .sticky_index(raw_offset(self, selection.focus), assoc=Before)
    .unwrap(),
  }
}

///|
fn Store::resolve(self : Store, anchors : Anchors) -> @core.Selection {
  let a = anchors.anchor
    .get_offset(self.doc)
    .map(value => value.index)
    .unwrap_or(1)
  let b = anchors.focus
    .get_offset(self.doc)
    .map(value => value.index)
    .unwrap_or(a)
  { anchor: domain_point(self, a), focus: domain_point(self, b), }
}

///|
fn put_marker(
  text : @yrs.Text,
  offset : Int32,
  id : String,
  kind : @core.TextKind,
  path : Array[String],
) -> Unit {
  text.insert_embed(
    offset,
    Object([("block", String(id))]),
    attributes=marker_attributes(kind, path),
  )
}

///|
fn Store::new(
  client_id~ : UInt64,
  initial? : @core.Document,
) -> Result[Store, String] {
  if client_id > 9007199254740991UL {
    return Err("Client IDs must be unique 53-bit unsigned integers.")
  }
  if initial is Some(document) && document.validate() is Some(error) {
    return Err(error)
  }
  let doc = @yrs.Doc(client_id~, offset_kind=Utf16, skip_gc=false)
  let text = doc.get_or_insert_text("ourdocs.blocks.v1")
  if initial is Some(document) {
    let paths = document.quote_paths()
    try! doc.transact(
      _ => {
        for leaf in document.leaves() {
          put_marker(text, text.length(), leaf.id, leaf.kind, paths[leaf.id])
          for run in leaf.runs {
            text.insert_with_attributes(
              text.length(),
              run.text,
              inline_attributes(run.marks),
            )
          }
        }
      },
      origin=b"bootstrap",
    )
  }
  // Capture boundaries are explicit commands, rather than wall-clock gaps.
  // A constant clock groups composition updates until end_composition resets it.
  let undo : @yrs.UndoManager[Anchors?] = @yrs.UndoManager(
    clock=() => 1UL,
    capture_timeout_millis=1UL,
    tracked_origins=[b"editor"],
  )
  let order = doc.get_or_insert_array("ourdocs.block-order.v1")
  undo.expand_scope(Text(text))
  undo.expand_scope(Array(order))
  Ok({ doc, text, order, undo, })
}

///|
fn apply_operation(store : Store, operation : @core.Operation) -> Unit {
  match operation {
    ReplaceRange(left, right, value, marks, ids) =>
      replace_ordered_range(store, left, right, value, marks, ids)
    MoveTextBlock(id, target, after) => record_move(store, id, target, after)
    RemoveTextBlock(id) =>
      if ordered_entries(store).iter().find_first(item => item.id == id)
        is Some(item) {
        let ranges = item.pieces.map(piece => {
          (piece.marker, 1 + piece.runs.map(run => run.text).join("").length())
        })
        ranges.sort_by((a, b) => b.0.compare(a.0))
        for (at, length) in ranges {
          store.text.remove_range(at, length)
        }
      }
    DuplicateTextBlock(source, id) =>
      if ordered_entries(store).iter().find_first(item => item.id == source)
        is Some(item) {
        let mut at = raw_offset(store, {
          block: source,
          offset: item.runs.map(run => run.text).join("").length(),
        })
        put_marker(store.text, at, id, item.kind, item.path)
        at += 1
        for run in item.runs {
          store.text.insert_with_attributes(
            at,
            run.text,
            inline_attributes(run.marks),
          )
          at += run.text.length()
        }
        if uses_ordered_ranges(store) {
          record_move(store, id, source, true)
        }
      }
    SetBlockKind(id, kind) =>
      for item in entries(store) {
        if item.id == id {
          store.text.format(item.marker, 1, [("block-kind", kind_value(kind))])
        }
      }
    SetQuotePath(id, path) =>
      for item in entries(store) {
        if item.id == id {
          store.text.format(item.marker, 1, [
            (
              "quote-path",
              Array(
                ReadOnlyArray::from_array(path.map(id => @yrs.String(id))[:]),
              ),
            ),
          ])
        }
      }
    FormatRange(left, right, mark, enabled) => {
      let spans = raw_spans(store, left, right)
      let (key, value) = match mark {
        Bold => ("bold", @yrs.Bool(true))
        Italic => ("italic", Bool(true))
        Code => ("code", Bool(true))
        Link(url) => ("link", String(url))
      }
      for (item, from, to) in spans {
        if to > from {
          store.text.format(item.marker + 1 + from, to - from, [
            (key, if enabled { value } else { Null }),
          ])
        }
      }
    }
  }
}

///|
/// History retains CRDT deltas and relative selections, never document snapshots.
/// Ordinary commands are separate undo units; composition explicitly groups them.
fn Store::commit(
  self : Store,
  operations : Array[@core.Operation],
  before : @core.Selection,
  composing~ : Bool = false,
) -> Unit {
  if operations.is_empty() {
    return
  }
  if !composing {
    self.undo.reset()
  }
  let anchors = self.anchors(before)
  self.undo.observe_item_added("selection", (event, _) => {
    event.set_meta(Some(anchors))
  })
  try! self.doc.transact(
    _ => {
      for operation in operations {
        apply_operation(self, operation)
      }
    },
    origin=b"editor",
  )
  self.undo.unobserve_item_added("selection") |> ignore
  if !composing {
    self.undo.reset()
  }
}

///|
fn Store::end_composition(self : Store) -> Unit {
  self.undo.reset()
}

///|
fn Store::clear_history(self : Store) -> Unit {
  self.undo.clear_all()
  self.undo.reset()
}

///|
fn Store::can_undo(self : Store) -> Bool {
  self.undo.can_undo()
}

///|
fn Store::can_redo(self : Store) -> Bool {
  self.undo.can_redo()
}

///|
fn Store::undo(self : Store, current : @core.Selection) -> @core.Selection {
  let before = self.anchors(current)
  let stack = self.undo.undo_stack()
  let target = if stack.length() > 0 {
    stack[stack.length() - 1].meta
  } else {
    None
  }
  self.undo.observe_item_added("selection", (event, _) => {
    event.set_meta(Some(before))
  })
  let changed = self.undo.undo()
  self.undo.unobserve_item_added("selection") |> ignore
  if changed && target is Some(target) {
    self.resolve(target)
  } else {
    self.resolve(before)
  }
}

///|
fn Store::redo(self : Store, current : @core.Selection) -> @core.Selection {
  let before = self.anchors(current)
  let stack = self.undo.redo_stack()
  let target = if stack.length() > 0 {
    stack[stack.length() - 1].meta
  } else {
    None
  }
  self.undo.observe_item_added("selection", (event, _) => {
    event.set_meta(Some(before))
  })
  let changed = self.undo.redo()
  self.undo.unobserve_item_added("selection") |> ignore
  if changed && target is Some(target) {
    self.resolve(target)
  } else {
    self.resolve(before)
  }
}

///|
fn Store::export_update(self : Store) -> Bytes {
  self.doc.encode_state_as_update_v1()
}

///|
fn Store::state_vector(self : Store) -> Bytes {
  self.doc.state_vector().encode_v1()
}

///|
fn Store::diff(self : Store, remote : Bytes) -> Result[Bytes, String] {
  Ok(self.doc.encode_diff_v1(@yrs.StateVector::decode_v1(remote))) catch {
    _ => Err("Invalid state vector.")
  }
}

///|
fn Store::receive(self : Store, update : Bytes) -> Result[Unit, String] {
  try {
    self.doc.transact(_ => self.doc.apply_update_v1(update), origin=b"remote")
    Ok(())
  } catch {
    _ => Err("Invalid collaborative update.")
  }
}

///|
/// Forward every packet, including cleanup operations emitted during remote
/// imports. Transport owns delivery; duplicate updates are safe.
fn Store::observe(
  self : Store,
  key : String,
  callback : (Bytes) -> Unit,
) -> Unit {
  self.doc.observe_update_v1(key, (packet, _) => callback(packet))
}

///|
fn Store::unobserve(self : Store, key : String) -> Unit {
  self.doc.unobserve_update_v1(key) |> ignore
}

///|
fn Store::destroy(self : Store) -> Unit {
  self.undo.destroy()
  self.doc.destroy()
}
