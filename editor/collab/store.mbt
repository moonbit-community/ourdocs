///|
/// Opaque relative positions keep shared-type details outside the editor model.
pub struct Anchors {
  anchor : @yrs.StickyIndex
  focus : @yrs.StickyIndex
  created_root : String?
  empty_code : EmptyCodeAnchor?
}

///|
pub struct EmptyCodeAnchor {
  block : String
  index : @yrs.StickyIndex
  marks : Array[@core.Mark]
  created : Bool
}

///|
priv enum EmptyCodeHistory {
  Open(@core.Point, Array[@core.Mark])
  Close(@core.Point)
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
priv struct BlockProjection {
  physical : Array[Entry]
  ordered : Array[Entry]
}

///|
fn project_blocks(store : Store) -> BlockProjection {
  let physical = entries(store)
  { physical, ordered: ordered_entries(store, physical~), }
}

///|
/// The committed document authority. document() returns a domain projection;
/// submit operations instead of modifying that projection independently.
pub struct Store {
  doc : @yrs.Doc
  text : @yrs.Text
  order : @yrs.ArrayRef
  // Invalidate at mutations so yrs need not materialize collection events.
  mut order_replay : OrderReplay?
  // Filled by the committed view and dropped before the next shared mutation.
  priv mut entry_cache : Array[Entry]?
  priv mut prior_entries : Array[Entry]?
  priv mut indexes_text : Bool
  tables : @yrs.ArrayRef
  mermaid_geometry : @yrs.MapRef
  mut undo : @yrs.UndoManager[Anchors?]
}

///|
fn kind_value(kind : @core.TextKind) -> @yrs.Any {
  @yrs.Integer(
    match kind.list_base() {
      Paragraph => 0L
      Heading(4) => 10L
      Heading(level) => level.to_int64()
      BulletedList => 4L
      NumberedList => 5L
      NestedList(_, _) => 0L
      CodeBlock(_)
      | NamedCodeBlock(_, _)
      | CodeBlockWithHeight(_, _, _)
      | CodeBlockWithDisplay(_, _, _, _) => 6L
      Divider => 7L
      Image(_) => 8L
      Todo(_, _) | ScheduledTodo(_, _, _) => 9L
      MathBlock(_) => 11L
      Attachment(_) => 12L
    },
  )
}

///|
fn code_filename_attribute(filename : String) -> @yrs.Any {
  if filename.is_empty() {
    Null
  } else {
    String(filename)
  }
}

///|
fn code_flag_attribute(value : Bool, default_value : Bool) -> @yrs.Any {
  if value != default_value {
    Bool(value)
  } else {
    Null
  }
}

///|
fn code_height_attribute(pixels : Int32?) -> @yrs.Any {
  match pixels {
    Some(value) => Integer(value.to_int64())
    None => Null
  }
}

///|
fn code_metadata_attributes(kind : @core.TextKind) -> Array[(String, @yrs.Any)] {
  let height = kind.code_height()
  let display = kind.code_display()
  let defaults = @core.CodeDisplay::default()
  [
    ("code-filename", code_filename_attribute(kind.code_filename())),
    ("code-height-limited", code_flag_attribute(height.limited, false)),
    ("code-height", code_height_attribute(height.pixels)),
    (
      "code-word-wrap",
      code_flag_attribute(display.word_wrap, defaults.word_wrap),
    ),
    (
      "code-line-numbers",
      code_flag_attribute(display.line_numbers, defaults.line_numbers),
    ),
    (
      "code-bracket-matching",
      code_flag_attribute(display.bracket_matching, defaults.bracket_matching),
    ),
  ]
}

///|
fn image_alignment_attribute(alignment : @core.ImageAlignment) -> @yrs.Any {
  if alignment is Left {
    Bool(true)
  } else {
    Null
  }
}

///|
fn image_hi_dpi_attribute(enabled : Bool) -> @yrs.Any {
  if enabled {
    Bool(true)
  } else {
    Null
  }
}

///|
fn math_block_attribute(kind : @core.TextKind) -> @yrs.Any {
  match kind {
    @core.MathBlock(source) => String(source)
    _ => Null
  }
}

///|
fn attachment_marker_attribute(kind : @core.TextKind) -> @yrs.Any {
  match kind {
    Attachment(attrs) => String(@json.to_json(attrs).stringify())
    _ => Null
  }
}

///|
fn image_marker_attributes(kind : @core.TextKind) -> Array[(String, @yrs.Any)] {
  if kind is Image(attrs) {
    // Each display option has its own CRDT attribute so concurrent edits merge.
    let metadata = { ..attrs, alignment: None, hi_dpi: None, }
    [
      ("image", String(metadata.to_json().stringify())),
      ("image-align-left", image_alignment_attribute(attrs.block_alignment())),
      ("image-hi-dpi", image_hi_dpi_attribute(attrs.is_hi_dpi())),
    ]
  } else {
    [("image", Null), ("image-align-left", Null), ("image-hi-dpi", Null)]
  }
}

///|
/// Minimum reader capability for the shared state, including ordered fragments.
pub fn Session::required_schema(self : Session) -> Int32 {
  let items = entries(self.store)
  if items.any(item => item.kind is Attachment(_)) {
    16
  } else if items.any(item => item.kind is @core.MathBlock(_)) {
    15
  } else if items.any(item => {
      item.runs.any(run => run.marks.any(mark => mark is Math(_)))
    }) {
    14
  } else if items.any(item => {
      item.kind.code_language() is Some(language) &&
      !@core.is_legacy_code_language(language)
    }) {
    13
  } else if items.any(item => item.kind.todo_due() is Some(_)) {
    12
  } else if items.any(item => {
      item.runs.any(run => run.marks.any(mark => mark is Mention(_)))
    }) {
    11
  } else if items.any(item => item.kind is Heading(4)) {
    10
  } else if items.any(item => item.kind.is_todo()) {
    9
  } else if self.store.tables.length() > 0 {
    8
  } else if items.any(item => item.kind is Image(_)) {
    7
  } else if items.any(item => item.kind == Divider) {
    6
  } else if items.any(item => item.kind.is_code()) {
    5
  } else if items.any(item => item.kind.list_depth() > 0) {
    4
  } else if items.any(item => item.kind.is_list()) {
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
    ("math-block-source", math_block_attribute(kind)),
    ("attachment", attachment_marker_attribute(kind)),
    ..image_marker_attributes(kind),
    (
      "code-language",
      match kind.code_language() {
        Some(language) => @yrs.String(language)
        None => Null
      },
    ),
    ..code_metadata_attributes(kind),
    ("list-depth", @yrs.Integer(kind.list_depth().to_int64())),
    (
      "todo-checked",
      if kind.is_todo() {
        @yrs.Bool(kind.todo_checked())
      } else {
        Null
      },
    ),
    ("todo-due", todo_due_attribute(kind.todo_due())),
    ("merge-parent", Null),
    (
      "quote-path",
      @yrs.Array(
        ReadOnlyArray::from_array(path.map(value => @yrs.String(value))[:]),
      ),
    ),
    ("bold", Null),
    ("italic", Null),
    ("underline", Null),
    ("strikethrough", Null),
    ("foreground", Null),
    ("background", Null),
    ("code", Null),
    ("math", Null),
    ("link", Null),
    ("mention", Null),
  ]
}

///|
fn todo_due_attribute(due : @core.TodoDue?) -> @yrs.Any {
  match due {
    Some(value) => String(@json.to_json(value).stringify())
    None => Null
  }
}

///|
fn inline_attributes(marks : Array[@core.Mark]) -> Array[(String, @yrs.Any)] {
  let attrs : Array[(String, @yrs.Any)] = [
    ("bold", Null),
    ("italic", Null),
    ("underline", Null),
    ("strikethrough", Null),
    ("foreground", Null),
    ("background", Null),
    ("code", Null),
    ("math", Null),
    ("link", Null),
    ("mention", Null),
    ("block-kind", Null),
    ("image", Null),
    ("attachment", Null),
    ("math-block-source", Null),
    ("image-align-left", Null),
    ("image-hi-dpi", Null),
    ("code-language", Null),
    ("code-filename", Null),
    ("code-height-limited", Null),
    ("code-height", Null),
    ("code-word-wrap", Null),
    ("code-line-numbers", Null),
    ("code-bracket-matching", Null),
    ("list-depth", Null),
    ("todo-checked", Null),
    ("quote-path", Null),
    ("merge-parent", Null),
  ]
  for mark in marks {
    attrs.push(
      match mark {
        Bold => ("bold", Bool(true))
        Italic => ("italic", Bool(true))
        Underline => ("underline", Bool(true))
        Strikethrough => ("strikethrough", Bool(true))
        Foreground(color) => ("foreground", String(color.key()))
        Background(color) => ("background", String(color.key()))
        Code => ("code", Bool(true))
        Math(id) => ("math", String(id))
        Link(url) => ("link", String(url))
        Mention(mention) =>
          ("mention", String(@json.to_json(mention).stringify()))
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
      ("underline", Bool(true)) => marks.push(Underline)
      ("strikethrough", Bool(true)) => marks.push(Strikethrough)
      ("foreground", String(value)) if @core.TextColor::from_key(value)
        is Some(color) => marks.push(Foreground(color))
      ("background", String(value)) if @core.BackgroundColor::from_key(value)
        is Some(color) => marks.push(Background(color))
      ("code", Bool(true)) => marks.push(Code)
      ("math", String(id)) if !id.is_empty() && id.length() <= 128 =>
        marks.push(Math(id))
      ("link", String(url)) if @core.safe_link(url) => marks.push(Link(url))
      ("mention", String(raw)) if raw.length() <= 1600 => {
        let mention : @core.Mention = @json.from_json(@json.parse(raw)) catch {
          _ => continue
        }
        if mention.valid() {
          marks.push(Mention(mention))
        }
      }
      _ => ()
    }
  }
  marks
}

///|
fn entries(store : Store) -> Array[Entry] {
  if store.entry_cache is Some(entries) {
    return entries
  }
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
          let mut depth = 0
          let mut language = "text"
          let mut filename = ""
          let mut height : @core.CodeHeight = { limited: false, pixels: None, }
          let mut display = @core.CodeDisplay::default()
          let mut image : @core.ImageAttributes? = None
          let mut image_align_left = false
          let mut image_hi_dpi = false
          let mut is_image = false
          let mut is_attachment = false
          let mut attachment : @core.AttachmentAttributes? = None
          let mut math_block_source = ""
          let mut checked = false
          let mut due : @core.TodoDue? = None
          let mut parent : String? = None
          let mut path : Array[String] = []
          for (key, value) in chunk.attributes {
            match (key, value) {
              ("list-depth", Integer(value)) if value >= 0L && value <= 8L =>
                depth = value.to_int()
              ("merge-parent", String(id)) => parent = Some(id)
              ("block-kind", Integer(level)) if level >= 1L && level <= 3L =>
                kind = Heading(level.to_int())
              ("block-kind", Integer(4L)) => kind = BulletedList
              ("block-kind", Integer(5L)) => kind = NumberedList
              ("block-kind", Integer(6L)) => kind = CodeBlock("text")
              ("block-kind", Integer(7L)) => kind = Divider
              ("block-kind", Integer(8L)) => is_image = true
              ("block-kind", Integer(9L)) => kind = Todo(false, 0)
              ("block-kind", Integer(10L)) => kind = Heading(4)
              ("block-kind", Integer(11L)) => kind = @core.MathBlock("")
              ("block-kind", Integer(12L)) => is_attachment = true
              ("attachment", String(value)) if value.length() <= 2048 =>
                attachment = Some(@json.from_json(@json.parse(value))) catch {
                  _ => None
                }
              ("math-block-source", String(value)) => math_block_source = value
              ("todo-checked", Bool(value)) => checked = value
              ("todo-due", String(value)) if value.length() <= 256 =>
                due = Some(@json.from_json(@json.parse(value))) catch {
                  _ => None
                }
              ("image", String(value)) =>
                image = Some(@json.from_json(@json.parse(value))) catch {
                  _ => None
                }
              ("image-align-left", Bool(true)) => image_align_left = true
              ("image-hi-dpi", Bool(true)) => image_hi_dpi = true
              ("code-language", String(value)) => language = value
              ("code-filename", String(value)) => filename = value
              ("code-height-limited", Bool(value)) =>
                height = { ..height, limited: value, }
              ("code-height", Integer(value)) if value > 0L &&
                value <= 2147483647L =>
                height = { ..height, pixels: Some(value.to_int()), }
              ("code-word-wrap", Bool(value)) =>
                display = { ..display, word_wrap: value, }
              ("code-line-numbers", Bool(value)) =>
                display = { ..display, line_numbers: value, }
              ("code-bracket-matching", Bool(value)) =>
                display = { ..display, bracket_matching: value, }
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
            kind: if is_image {
              let attrs = image.unwrap_or_else(() => {
                @core.ImageAttributes::new("", "")
              })
              Image({
                ..attrs,
                alignment: if image_align_left {
                  Some(Left)
                } else {
                  None
                },
                hi_dpi: if image_hi_dpi {
                  Some(true)
                } else {
                  None
                },
              })
            } else if is_attachment {
              Attachment(
                attachment.unwrap_or({
                  attachment_id: "",
                  filename: "",
                  size: 0,
                }),
              )
            } else if kind.is_code() {
              @core.code_kind(language, filename, height~, display~)
            } else if kind.is_todo() {
              @core.todo_kind(checked, depth, due)
            } else if kind is @core.MathBlock(_) {
              @core.MathBlock(math_block_source)
            } else {
              kind.with_list_depth(depth)
            },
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
  let combined : Array[Entry] = []
  for item in output {
    let piece = { id: item.id, marker: item.marker, runs: item.runs, }
    if item.id.contains("|p") &&
      combined.search_by(value => value.id == item.id) is Some(index) {
      let previous = combined[index]
      combined[index] = {
        ..previous,
        runs: [..previous.runs, ..item.runs],
        pieces: [..previous.pieces, piece],
      }
    } else {
      combined.push({ ..item, pieces: [piece], })
    }
  }
  combined
}

///|
/// Contiguous quote paths form containers. Disjoint fragments receive stable
/// derived IDs. Projection repairs never write back to shared state, so peers
/// cannot race by emitting conflicting normalization operations.
fn Store::document(
  self : Store,
  ordered? : Array[Entry],
  cache_entries~ : Bool = false,
) -> @core.Document {
  let definitions = table_definitions(self)
  let cell_keys = definitions.map((id, data) => table_content_keys(id, data))
  let items = ordered
    .unwrap_or_else(() => {
      let physical = entries(self)
      if cache_entries {
        self.entry_cache = Some(physical)
      }
      ordered_entries(self, physical~)
    })
    .filter(item => {
      for index, id in item.path {
        if cell_keys.get(id) is Some(keys) &&
          (
            index + 1 >= item.path.length() ||
            !keys.contains(item.path[index + 1])
          ) {
          return false
        }
      }
      true
    })
  if items.is_empty() {
    return @core.Document::empty()
  }
  let used : Set[String] = Set::from_array(items.map(item => item.id))
  fn build(items : Array[Entry], depth : Int32) -> Array[@core.Block] {
    let output : Array[@core.Block] = []
    let mut cursor = 0
    while cursor < items.length() {
      let item = items[cursor]
      if item.path.length() <= depth || depth >= 32 {
        output.push(Text(item.id, item.kind, item.runs))
        cursor += 1
      } else {
        let original = item.path[depth]
        let mut next = cursor + 1
        while next < items.length() &&
              items[next].path.length() > depth &&
              items[next].path[depth] == original {
          next += 1
        }
        if definitions.get(original) is Some(data) {
          if data.rows.is_empty() {
            cursor = next
            continue
          }
          let cells = Map([])
          let keys = cell_keys[original]
          for cell in keys {
            let content = items.filter(entry => {
              entry.path.length() > depth + 1 &&
              entry.path[depth] == original &&
              entry.path[depth + 1] == cell
            })
            if !content.is_empty() {
              cells[cell] = build(content, depth + 2)
            }
          }
          if !used.contains(original) {
            used.insert(original)
            output.push(
              Table(
                original,
                { ..data, cells, }.normalize_merged_content(original),
              ),
            )
          }
        } else {
          let mut id = original
          if used.contains(id) {
            id = "\{original}~\{item.id}~\{depth}"
          }
          while used.contains(id) {
            id += "~"
          }
          used.insert(id)
          output.push(
            Quote(id, build(items[cursor:next].to_owned(), depth + 1)),
          )
        }
        cursor = next
      }
    }
    output
  }
  fn source_text(blocks : Array[@core.Block]) -> Array[@core.Block] {
    blocks.map(block => {
      match block {
        Quote(id, children) => Quote(id, source_text(children))
        Table(id, data) => Table(id, data.map_cells(id, source_text))
        Text(id, kind, runs) =>
          Text(
            id,
            if kind.is_atomic() && runs.any(run => !run.text.is_empty()) {
              Paragraph
            } else {
              kind
            },
            if kind.is_code() {
              runs.map(run => { text: run.text, marks: [], })
            } else {
              runs.map(run => {
                ..run,
                text: run.text.replace_all(old="\n", new="\u2028"),
              })
            },
          )
      }
    })
  }
  @core.Document::{ blocks: source_text(build(items, 0)), }
  .copy()
  .normalize_lists()
}

///|
fn raw_offset(
  store : Store,
  point : @core.Point,
  ordered? : Array[Entry],
) -> Int32 {
  for item in ordered.unwrap_or_else(() => ordered_entries(store)) {
    if item.id == point.block {
      if item.kind.is_atomic() && item.runs.all(run => run.text.is_empty()) {
        return item.marker + point.offset.max(0).min(1)
      }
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
fn domain_point(
  store : Store,
  raw : Int32,
  anchor : @yrs.StickyIndex,
  physical? : Array[Entry],
  ordered? : Array[Entry],
) -> @core.Point {
  let physical = physical.unwrap_or_else(() => entries(store))
  let ordered = ordered.unwrap_or_else(() => ordered_entries(store, physical~))
  for item in ordered {
    if item.kind.is_atomic() &&
      item.runs.all(run => run.text.is_empty()) &&
      (raw == item.marker || raw == item.marker + 1) &&
      anchor.id() ==
      store.text.sticky_index(item.marker, assoc=After).unwrap().id() {
      return { block: item.id, offset: raw - item.marker, }
    }
  }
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
  for item in ordered {
    let mut offset = 0
    for piece in item.pieces {
      let length = piece.runs.map(run => run.text).join("").length()
      if piece.marker == current.marker {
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
  ensure_table_paragraph(self, selection.anchor.block)
  if selection.focus.block != selection.anchor.block {
    ensure_table_paragraph(self, selection.focus.block)
  }
  self.projected_anchors(selection, project_blocks(self))
}

///|
fn Store::projected_anchors(
  self : Store,
  selection : @core.Selection,
  projection : BlockProjection,
) -> Anchors {
  let { physical, ordered, } = projection
  let anchor = projected_point_anchor(
    self,
    physical,
    ordered,
    selection.anchor,
    Before,
  )
  {
    anchor,
    focus: if selection.anchor == selection.focus {
      anchor
    } else {
      projected_point_anchor(self, physical, ordered, selection.focus, Before)
    },
    created_root: None,
    empty_code: None,
  }
}

///|
/// Bind both sides of an atom to its marker, not the adjoining text boundary.
fn point_anchor(
  store : Store,
  point : @core.Point,
  association : @yrs.Assoc,
) -> @yrs.StickyIndex {
  ensure_table_paragraph(store, point.block)
  let physical = entries(store)
  let ordered = ordered_entries(store, physical~)
  projected_point_anchor(store, physical, ordered, point, association)
}

///|
fn projected_point_anchor(
  store : Store,
  physical : Array[Entry],
  ordered : Array[Entry],
  point : @core.Point,
  association : @yrs.Assoc,
) -> @yrs.StickyIndex {
  let raw = raw_offset(store, point, ordered~)
  let leaf = ordered.iter().find_first(leaf => leaf.id == point.block).unwrap()
  let assoc = if leaf.kind.is_atomic() &&
    leaf.runs.all(run => run.text.is_empty()) {
    if point.offset == 0 {
      @yrs.After
    } else {
      Before
    }
  } else if physical.any(item => item.kind.is_atomic() && item.marker == raw) {
    Before
  } else {
    association
  }
  store.text.sticky_index(raw, assoc~).unwrap()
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
  let { physical, ordered, } = project_blocks(self)
  {
    anchor: domain_point(self, a, anchors.anchor, physical~, ordered~),
    focus: domain_point(self, b, anchors.focus, physical~, ordered~),
  }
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
  // Keep deleted rich-text boundaries addressable by remote undo. Automatic
  // cleanup can delete formatting that a peer still retains in its history.
  let doc = @yrs.Doc(
    client_id~,
    offset_kind=Utf16,
    skip_gc=false,
    cleanup_formatting=false,
  )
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
  let order = doc.get_or_insert_array("ourdocs.block-order.v1")
  let tables = doc.get_or_insert_array("ourdocs.tables.v1")
  let mermaid_geometry = doc.get_or_insert_map("ourdocs.mermaid-geometry.v1")
  let undo = history(text, order, tables)
  let store = {
    doc,
    text,
    order,
    order_replay: None,
    entry_cache: None,
    prior_entries: None,
    indexes_text: false,
    tables,
    mermaid_geometry,
    undo,
  }
  if initial is Some(document) {
    for id, data in document.table_definitions() {
      edit_table(store, id, Create(data.rows, data.columns))
      edit_table(store, id, SetHeaderRow(data.header_row))
      edit_table(store, id, SetHeaderColumn(data.header_column))
      edit_table(store, id, SetFillColumn(data.fill_column))
      edit_table(store, id, SetAlignment(data.alignment))
      for edit in data.property_edits(id) {
        edit_table(store, id, edit)
      }
    }
  }
  Ok(store)
}

///|
fn history(
  text : @yrs.Text,
  order : @yrs.ArrayRef,
  tables : @yrs.ArrayRef,
  undo_items~ : Array[@yrs.StackItem[Anchors?]] = [],
  redo_items~ : Array[@yrs.StackItem[Anchors?]] = [],
) -> @yrs.UndoManager[Anchors?] {
  // The session sets capture boundaries; yrs only merges adjacent captures.
  let undo : @yrs.UndoManager[Anchors?] = @yrs.UndoManager(
    clock=() => 1UL,
    capture_timeout_millis=1UL,
    tracked_origins=[b"editor"],
    init_undo_stack=undo_items,
    init_redo_stack=redo_items,
  )
  undo.expand_scope(Text(text))
  undo.expand_scope(Array(order))
  undo.expand_scope(Array(tables))
  undo
}

///|
fn apply_operation(
  store : Store,
  operation : @core.Operation,
  projection? : BlockProjection,
) -> Unit {
  match operation {
    EditTable(id, edit) => edit_table(store, id, edit)
    ReplaceRange(left, right, value, marks, ids) =>
      replace_range_with_text(
        store,
        left,
        right,
        value.split("\n").map(v => v.to_owned()).to_array(),
        marks,
        ids,
        projection?,
      )
    ReplaceParts(left, right, parts, marks, ids) =>
      replace_range_with_text(
        store,
        left,
        right,
        parts,
        marks,
        ids,
        projection?,
      )
    ReplaceRichParts(left, right, parts) =>
      replace_ordered_range(store, left, right, parts, projection?)
    MoveTextBlock(id, target, after) => record_move(store, id, target, after)
    MoveListSubtree(ids, target, after) =>
      record_group_move(store, ids, target, after)
    MoveContainerBlock(id, leaves, target, after, parent) =>
      record_structural_move(store, [id], leaves, target, after, parent)
    MoveSectionBlocks(containers, leaves, target, after, parent) =>
      record_structural_move(store, containers, leaves, target, after, parent)
    SetTodoChecked(id, checked) =>
      if ordered_entries(store).iter().find_first(item => item.id == id)
        is Some(item) &&
        item.kind.is_todo() {
        for piece in item.pieces {
          store.text.format(piece.marker, 1, [
            ("todo-checked", @yrs.Bool(checked)),
          ])
        }
      }
    SetTodoDue(id, due) =>
      if ordered_entries(store).iter().find_first(item => item.id == id)
        is Some(item) &&
        item.kind.is_todo() {
        for piece in item.pieces {
          store.text.format(piece.marker, 1, [
            ("todo-due", todo_due_attribute(due)),
          ])
        }
      }
    SetListDepth(id, depth) =>
      for item in entries(store) {
        if item.id == id {
          store.text.format(item.marker, 1, [
            ("list-depth", @yrs.Integer(depth.to_int64())),
          ])
        }
      }
    RemoveTextBlock(id) => {
      let ordered = ordered_entries(store)
      if ordered.iter().find_first(item => item.id == id) is Some(item) {
        let ranges = item.pieces.map(piece => {
          (piece.marker, 1 + piece.runs.map(run => run.text).join("").length())
        })
        ranges.sort_by((a, b) => b.0.compare(a.0))
        for (at, length) in ranges {
          store.text.remove_range(at, length)
        }
        if store.order.length() > 0 {
          preserve_order_after_removal(store, ordered, id)
        }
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
            inline_attributes(run.without_mention().marks),
          )
          at += run.text.length()
        }
        if uses_ordered_ranges(store) {
          record_move(store, id, source, true)
        }
      }
    AppendRootParagraph(reference, id) => {
      // A marker inserted at the reference's text end can capture a peer's
      // concurrent tail insertion. Keep physical text boundaries intact and
      // position this root marker through the existing logical order log.
      put_marker(store.text, 0, id, Paragraph, [])
      record_move(store, id, reference, true)
    }
    InsertTextBlock(reference, id, kind, after) => {
      let logical = ordered_entries(store)
      if logical.iter().find_first(item => item.id == reference) is Some(item) {
        let at = if after {
          let last = item.pieces.last().unwrap()
          last.marker + 1 + last.runs.map(run => run.text).join("").length()
        } else {
          item.marker
        }
        put_marker(store.text, at, id, kind, item.path)
        if uses_ordered_ranges(store) {
          record_move(store, id, reference, after)
        }
      }
    }
    SetBlockKind(id, kind) =>
      if projection
        .map(value => value.ordered)
        .unwrap_or_else(() => ordered_entries(store))
        .iter()
        .find_first(item => item.id == id)
        is Some(logical) {
        for piece in logical.pieces {
          let mut at = piece.marker + 1
          for run in piece.runs {
            for i in 0..<run.text.length() {
              let ch = run.text.unsafe_get(i)
              if (kind.is_code() && !logical.kind.is_code() && ch == 0x2028) ||
                (!kind.is_code() && ch == 10) {
                store.text.remove_range(at + i, 1)
                store.text.insert_with_attributes(
                  at + i,
                  if kind.is_code() {
                    "\n"
                  } else {
                    "\u2028"
                  },
                  inline_attributes([]),
                )
              }
            }
            if (kind.is_code() || logical.kind.is_code()) &&
              !run.text.is_empty() {
              store.text.format(at, run.text.length(), inline_attributes([]))
            }
            at += run.text.length()
          }
        }
        // Donor markers share the same logical kind. Format them in physical
        // order so each retained prefix is visited only once.
        let attributes = [
          ("block-kind", kind_value(kind)),
          ("math-block-source", math_block_attribute(kind)),
          ("attachment", attachment_marker_attribute(kind)),
          (
            "todo-checked",
            if kind.is_todo() {
              @yrs.Bool(kind.todo_checked())
            } else {
              Null
            },
          ),
          ("todo-due", todo_due_attribute(kind.todo_due())),
          ..image_marker_attributes(kind),
          (
            "code-language",
            match kind.code_language() {
              Some(language) => String(language)
              None => Null
            },
          ),
        ]
        if !kind.is_code() || !logical.kind.is_code() {
          attributes.append(code_metadata_attributes(kind))
        }
        if !kind.is_list() {
          attributes.push(("list-depth", @yrs.Integer(0L)))
        }
        format_markers(
          store.text,
          logical.pieces.map(piece => piece.marker),
          ReadOnlyArray::from_array(attributes[:]),
        )
      }
    SetImageAlignment(id, _) | SetImageHiDpi(id, _) =>
      if ordered_entries(store)
        .iter()
        .find_first(item => item.id == id && item.kind is Image(_))
        is Some(item) {
        let attribute = match operation {
          SetImageAlignment(_, alignment) =>
            ("image-align-left", image_alignment_attribute(alignment))
          SetImageHiDpi(_, enabled) =>
            ("image-hi-dpi", image_hi_dpi_attribute(enabled))
          _ => abort("Expected an image block attribute operation")
        }
        store.text.format(item.marker, 1, [attribute])
      }
    SetCodeFilename(id, _)
    | SetCodeHeightLimit(id, _)
    | SetCodeHeight(id, _)
    | SetCodeWordWrap(id, _)
    | SetCodeLineNumbers(id, _)
    | SetCodeBracketMatching(id, _) =>
      if ordered_entries(store)
        .iter()
        .find_first(item => item.id == id && item.kind.is_code())
        is Some(item) {
        let defaults = @core.CodeDisplay::default()
        let attribute = match operation {
          SetCodeFilename(_, filename) =>
            ("code-filename", code_filename_attribute(filename))
          SetCodeHeightLimit(_, limited) =>
            ("code-height-limited", code_flag_attribute(limited, false))
          SetCodeHeight(_, pixels) =>
            ("code-height", code_height_attribute(pixels))
          SetCodeWordWrap(_, value) =>
            ("code-word-wrap", code_flag_attribute(value, defaults.word_wrap))
          SetCodeLineNumbers(_, value) =>
            (
              "code-line-numbers",
              code_flag_attribute(value, defaults.line_numbers),
            )
          SetCodeBracketMatching(_, value) =>
            (
              "code-bracket-matching",
              code_flag_attribute(value, defaults.bracket_matching),
            )
          _ => abort("Expected a code block attribute operation")
        }
        store.text.format(item.marker, 1, [attribute])
      }
    SetQuotePath(id, path) =>
      for item in entries(store) {
        if item.id == id && item.path != path {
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
      let spans = piece_spans(
        logical_spans(
          store,
          left,
          right,
          ordered?=projection.map(p => p.ordered),
        ),
      )
      let (key, value) = match mark {
        Bold => ("bold", @yrs.Bool(true))
        Italic => ("italic", Bool(true))
        Underline => ("underline", Bool(true))
        Strikethrough => ("strikethrough", Bool(true))
        Foreground(color) => ("foreground", String(color.key()))
        Background(color) => ("background", String(color.key()))
        Code => ("code", Bool(true))
        Math(id) => ("math", String(id))
        Link(url) => ("link", String(url))
        Mention(mention) if mention.valid() =>
          ("mention", String(@json.to_json(mention).stringify()))
        Mention(_) => return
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
/// Preserve visible fragments of historical quotes only when a local structural
/// edit can reconnect or remove their boundaries. Remote projection stays read-
/// only. Derived paths are materialized in the same undo transaction as the edit.
fn quote_path_repairs(
  store : Store,
  operations : Array[@core.Operation],
  ordered : Array[Entry],
) -> Array[@core.Operation] {
  guard ordered.any(item => !item.path.is_empty()) else { return [] }
  let touched : Set[String] = Set([])
  for operation in operations {
    match operation {
      SetQuotePath(id, _) | RemoveTextBlock(id) | DuplicateTextBlock(id, _) =>
        touched.insert(id)
      MoveTextBlock(id, target, _) => {
        touched.insert(id)
        touched.insert(target)
      }
      MoveListSubtree(ids, target, _)
      | MoveSectionBlocks(_, ids, target, _, _)
      | MoveContainerBlock(_, ids, target, _, _) => {
        for id in ids {
          touched.insert(id)
        }
        touched.insert(target)
      }
      ReplaceRange(left, right, text, _, ids) if left.block != right.block ||
        !ids.is_empty() ||
        text.contains("\n") =>
        for (item, _, _) in logical_spans(store, left, right, ordered~) {
          touched.insert(item.id)
        }
      ReplaceParts(left, right, parts, _, ids) if left.block != right.block ||
        !ids.is_empty() ||
        parts.length() > 1 =>
        for (item, _, _) in logical_spans(store, left, right, ordered~) {
          touched.insert(item.id)
        }
      ReplaceRichParts(left, right, _) =>
        for (item, _, _) in logical_spans(store, left, right, ordered~) {
          touched.insert(item.id)
        }
      _ => ()
    }
  }
  if touched.is_empty() {
    return []
  }
  let roots : Set[String] = Set([])
  for index, item in ordered {
    if touched.contains(item.id) {
      let from = (index - 1).max(0)
      let until = (index + 2).min(ordered.length())
      for i in from..<until {
        if !ordered[i].path.is_empty() {
          roots.insert(ordered[i].path[0])
        }
      }
    }
  }
  if roots.is_empty() {
    return []
  }
  let visible = store.document(ordered~).quote_paths()
  ordered
  .iter()
  .filter_map(item => {
    if !item.path.is_empty() &&
      roots.contains(item.path[0]) &&
      visible.get(item.id) is Some(path) &&
      path != item.path {
      Some(@core.SetQuotePath(item.id, path))
    } else {
      None
    }
  })
  .to_array()
}

///|
/// Materialize a repaired list run only when a local structural command edits
/// it. Remote projection stays read-only; untouched lists retain their history.
fn list_depth_repairs(
  store : Store,
  operations : Array[@core.Operation],
  projection : BlockProjection,
) -> Array[@core.Operation] {
  let { physical, ordered, } = projection
  guard ordered.any(item => item.kind.is_list()) else { return [] }
  let touched : Set[String] = Set([])
  for operation in operations {
    match operation {
      SetListDepth(id, _)
      | SetBlockKind(id, _)
      | SetQuotePath(id, _)
      | RemoveTextBlock(id)
      | DuplicateTextBlock(id, _) => touched.insert(id)
      MoveTextBlock(id, target, _) => {
        touched.insert(id)
        touched.insert(target)
      }
      MoveListSubtree(ids, target, _)
      | MoveSectionBlocks(_, ids, target, _, _)
      | MoveContainerBlock(_, ids, target, _, _) => {
        for id in ids {
          touched.insert(id)
        }
        touched.insert(target)
      }
      ReplaceRange(left, right, text, _, ids) if left.block != right.block ||
        !ids.is_empty() ||
        text.contains("\n") => {
        touched.insert(left.block)
        touched.insert(right.block)
      }
      ReplaceParts(left, right, parts, _, ids) if left.block != right.block ||
        !ids.is_empty() ||
        parts.length() > 1 => {
        touched.insert(left.block)
        touched.insert(right.block)
      }
      ReplaceRichParts(left, right, _) => {
        touched.insert(left.block)
        touched.insert(right.block)
      }
      _ => ()
    }
  }
  if touched.is_empty() {
    return []
  }
  let document = store.document(ordered~)
  let paths = document.quote_paths()
  let leaves = document.leaves()
  let direct = touched.copy()
  let path_changes : Set[String] = Set([])
  for operation in operations {
    if operation is SetQuotePath(id, _) {
      path_changes.insert(id)
    }
  }
  for index, leaf in leaves {
    if direct.contains(leaf.id) &&
      (!leaf.kind.is_list() || path_changes.contains(leaf.id)) {
      if index > 0 {
        touched.insert(leaves[index - 1].id)
      }
      if index + 1 < leaves.length() {
        touched.insert(leaves[index + 1].id)
      }
    }
  }
  let result : Array[@core.Operation] = []
  let run : Array[@core.Leaf] = []
  fn flush() {
    if run.any(leaf => touched.contains(leaf.id)) {
      for leaf in run {
        if physical.iter().find_first(item => item.id == leaf.id) is Some(item) &&
          item.kind.list_depth() != leaf.kind.list_depth() {
          result.push(SetListDepth(leaf.id, leaf.kind.list_depth()))
        }
      }
    }
    run.clear()
  }
  for leaf in leaves {
    if !leaf.kind.is_list() {
      flush()
    } else {
      if run.last() is Some(previous) && paths[previous.id] != paths[leaf.id] {
        flush()
      }
      run.push(leaf)
    }
  }
  flush()
  result
}

///|
/// A newline at the end of a lone root paragraph adds one marker. Its physical
/// position and empty contents follow from the committed insertion.
fn appended_paragraph_entries(
  projection : BlockProjection,
  operations : Array[@core.Operation],
  previous_length : Int32,
) -> Array[Entry]? {
  guard operations is [ReplaceRange(left, right, "\n", _, [id])] &&
    left == right &&
    projection.physical is [head] &&
    head.kind == Paragraph &&
    head.path.is_empty() &&
    head.parent is None &&
    head.pieces.length() == 1 &&
    head.marker == 0 &&
    head.id == left.block &&
    head.runs.fold(init=0, (size, run) => size + run.text.length()) ==
    left.offset &&
    left.offset + 1 == previous_length else {
    return None
  }
  Some([
    head,
    {
      id,
      kind: Paragraph,
      path: [],
      runs: [],
      marker: previous_length,
      parent: None,
      pieces: [{ id, marker: previous_length, runs: [], }],
    },
  ])
}

///|
/// History retains CRDT deltas and relative selections, never document snapshots.
/// Callers explicitly opt in to extending the previous undo item.
fn Store::commit(
  self : Store,
  operations : Array[@core.Operation],
  before : @core.Selection,
  merge~ : Bool = false,
  empty_code? : (@core.Point, Array[@core.Mark], Bool),
) -> Unit {
  if operations.is_empty() {
    return
  }
  if !merge {
    self.undo.reset()
  }
  let prepared : Set[String] = Set([])
  fn prepare(block : String) {
    if !prepared.contains(block) {
      prepared.insert(block)
      ensure_table_paragraph(self, block)
    }
  }
  prepare(before.anchor.block)
  prepare(before.focus.block)
  for operation in operations {
    let references = match operation {
      InsertTextBlock(reference, _, _, _) | DuplicateTextBlock(reference, _) =>
        [reference]
      MoveTextBlock(source, target, _) => [source, target]
      MoveListSubtree(_, target, _) => [target]
      MoveContainerBlock(_, leaves, target, _, _)
      | MoveSectionBlocks(_, leaves, target, _, _) => [..leaves, target]
      SetBlockKind(id, _)
      | SetQuotePath(id, _)
      | SetImageAlignment(id, _)
      | SetImageHiDpi(id, _)
      | SetCodeFilename(id, _)
      | SetCodeHeightLimit(id, _)
      | SetCodeHeight(id, _)
      | SetCodeWordWrap(id, _)
      | SetCodeLineNumbers(id, _)
      | SetCodeBracketMatching(id, _) => [id]
      FormatRange(left, right, _, _)
      | ReplaceRange(left, right, _, _, _)
      | ReplaceParts(left, right, _, _, _)
      | ReplaceRichParts(left, right, _) => [left.block, right.block]
      _ => []
    }
    for reference in references {
      prepare(reference)
    }
  }
  if empty_code is Some((point, _, _)) {
    prepare(point.block)
  }
  let projection = project_blocks(self)
  let repairs = list_depth_repairs(self, operations, projection)
  let quote_repairs = quote_path_repairs(self, operations, projection.ordered)
  let anchors = {
    ..self.projected_anchors(before, projection),
    empty_code: empty_code.map(edit => {
      let (point, marks, created) = edit
      {
        block: point.block,
        index: projected_point_anchor(
          self,
          projection.physical,
          projection.ordered,
          point,
          Before,
        ),
        marks,
        created,
      }
    }),
    created_root: operations
    .iter()
    .filter_map(operation => {
      match operation {
        AppendRootParagraph(_, id) => Some(id)
        _ => None
      }
    })
    .next(),
  }
  self.undo.observe_item_added("selection", (event, _) => {
    event.set_meta(Some(anchors))
  })
  let previous_length = self.text.length()
  if self.indexes_text {
    self.prior_entries = Some(projection.physical)
  }
  self.entry_cache = None
  defer {
    self.prior_entries = None
  }
  try! self.doc.transact(
    _ => {
      for operation in quote_repairs {
        apply_operation(self, operation)
      }
      for operation in repairs {
        apply_operation(self, operation)
      }
      // Formatting changes attributes but leaves text positions and block
      // order intact, so consecutive ranges can share the same projection.
      let mut positions = if repairs.is_empty() && quote_repairs.is_empty() {
        Some(projection)
      } else {
        None
      }
      for operation in operations {
        let formats = operation is FormatRange(_, _, _, _)
        if formats && positions is None {
          positions = Some(project_blocks(self))
        }
        apply_operation(self, operation, projection?=positions)
        if !formats {
          positions = None
        }
      }
    },
    origin=b"editor",
  )
  self.undo.unobserve_item_added("selection") |> ignore
  if self.entry_cache is None &&
    repairs.is_empty() &&
    quote_repairs.is_empty() &&
    self.text.length() == previous_length + 1 {
    self.entry_cache = appended_paragraph_entries(
      projection, operations, previous_length,
    )
  }
}

///|
fn Store::break_undo_group(self : Store) -> Unit {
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
fn Store::resolve_empty_code(
  self : Store,
  code : EmptyCodeAnchor,
) -> @core.Point? {
  code.index
  .get_offset(self.doc)
  .map(offset => domain_point(self, offset.index, code.index))
  .filter(point => point.block == code.block)
}

///|
fn Store::travel_history(
  self : Store,
  current : @core.Selection,
  redo~ : Bool,
) -> (@core.Selection, EmptyCodeHistory?) {
  let before = self.anchors(current)
  let stack = if redo { self.undo.redo_stack() } else { self.undo.undo_stack() }
  let target = stack.get(stack.length() - 1).bind(item => item.meta)
  if !redo &&
    target is Some({ created_root: Some(id), .. }) &&
    self.root_has_foreign_text(id, stack[stack.length() - 1]) {
    // The peer now owns content in this paragraph. Consume only its creation
    // undo item; deleting the physical marker would orphan that shared text.
    let remaining = stack[:stack.length() - 1].to_owned()
    let redo_items = self.undo.redo_stack()[:].to_owned()
    let previous = self.undo
    self.undo = history(
      self.text,
      self.order,
      self.tables,
      undo_items=remaining,
      redo_items~,
    )
    previous.destroy()
    return (current, None)
  }
  let empty_code = target.bind(value => value.empty_code)
  let close = empty_code
    .filter(code => code.created != redo)
    .bind(code => self.resolve_empty_code(code))
    .map(point => Close(point))
  self.undo.observe_item_added("selection", (event, _) => {
    event.set_meta(
      Some({
        ..before,
        created_root: target.bind(value => value.created_root),
        empty_code,
      }),
    )
  })
  self.order_replay = None
  if self.indexes_text {
    self.prior_entries = self.entry_cache
  }
  self.entry_cache = None
  defer {
    self.prior_entries = None
  }
  let changed = if redo { self.undo.redo() } else { self.undo.undo() }
  self.undo.unobserve_item_added("selection") |> ignore
  if changed && target is Some(target) {
    let change = if empty_code is Some(code) && code.created == redo {
      self.resolve_empty_code(code).map(point => Open(point, code.marks))
    } else {
      close
    }
    (self.resolve(target), change)
  } else {
    (self.resolve(before), None)
  }
}

///|
fn Store::root_has_foreign_text(
  self : Store,
  id : String,
  item : @yrs.StackItem[Anchors?],
) -> Bool {
  guard ordered_entries(self).iter().find_first(entry => entry.id == id)
    is Some(entry) else {
    return false
  }
  let inserted = @yrs.IdSet(ranges=item.insertions())
  for piece in entry.pieces {
    let length = piece.runs.map(run => run.text).join("").length()
    for offset in 0..<length {
      if self.text.sticky_index(piece.marker + 1 + offset, assoc=After)
        is Some(anchor) &&
        anchor.id() is Some(character) &&
        !inserted.contains(character) {
        return true
      }
    }
  }
  false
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
fn Store::receive(
  self : Store,
  update : Bytes,
) -> Result[@yrs.Transaction, String] {
  self.order_replay = None
  if self.indexes_text {
    self.prior_entries = self.entry_cache
  }
  self.entry_cache = None
  defer {
    self.prior_entries = None
  }
  Ok(
    self.doc.transact(
      transaction => {
        self.doc.apply_update_v1(update)
        transaction
      },
      origin=b"remote",
    ),
  ) catch {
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
  self.doc.unobserve_after_transaction("ourdocs.block-projection") |> ignore
  self.undo.destroy()
  self.doc.destroy()
}
