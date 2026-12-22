///|
pub fn safe_link(value : String) -> Bool {
  let lower = value.to_lower()
  (
    lower.has_prefix("https://") ||
    lower.has_prefix("http://") ||
    lower.has_prefix("mailto:")
  ) &&
  !value.contains("\n") &&
  !value.contains("\r") &&
  !value.contains("\u0000")
}

///|
pub fn Document::validate(self : Document) -> String? {
  let ids : Set[String] = Set([])
  fn walk(blocks : Array[Block], depth : Int32) -> String? {
    if depth > 32 {
      return Some("Block nesting exceeds 32 levels.")
    }
    if blocks.is_empty() {
      return Some("A document or quote must contain a text block.")
    }
    for block in blocks {
      let id = match block {
        Text(id, _, _) | Quote(id, _) | Table(id, _) => id
      }
      if id.is_empty() || ids.contains(id) {
        return Some("Block IDs must be nonempty and unique.")
      }
      ids.insert(id)
      match block {
        Table(table, data) => {
          if data.rows.is_empty() ||
            data.rows.length() > 200 ||
            data.columns.is_empty() ||
            data.columns.length() > 32 ||
            data.rows.length() * data.columns.length() > 4000 {
            return Some("Table dimensions exceed supported limits.")
          }
          if Set::from_array(data.rows).length() != data.rows.length() ||
            Set::from_array(data.columns.map(column => column.id)).length() !=
            data.columns.length() ||
            data.rows.any(id => id.is_empty()) ||
            data.columns.any(column => {
              column.id.is_empty() || column.width < 80 || column.width > 1600
            }) {
            return Some("Invalid table axes or column widths.")
          }
          if data.fill_column is Some(id) &&
            !data.columns.any(column => column.id == id) {
            return Some("A table fill column must exist.")
          }
          let merged_cells = Set([])
          if data.row_heights
            .keys()
            .any(row => {
              !data.rows.contains(row) ||
              data.row_heights[row] < 45 ||
              data.row_heights[row] > 1600
            }) {
            return Some("Invalid table row minimum height.")
          }
          for region in data.merges {
            let (region_rows, region_columns) = data.region_axes(region)
            if region_rows.is_empty() || region_columns.is_empty() {
              return Some("A merged cell must intersect the grid.")
            }
            let row_indices = region_rows.map(row => {
              data.rows.search(row).unwrap()
            })
            let column_indices = region_columns.map(column => {
              data.columns.search_by(c => c.id == column).unwrap()
            })
            if row_indices.last().unwrap() - row_indices[0] + 1 !=
              region_rows.length() ||
              column_indices.last().unwrap() - column_indices[0] + 1 !=
              region_columns.length() {
              return Some("Merged cells must form contiguous rectangles.")
            }
            for row in region_rows {
              for column in region_columns {
                let cell = table_cell_id(table, row, column)
                if merged_cells.contains(cell) {
                  return Some("Merged cells must not overlap.")
                }
                merged_cells.insert(cell)
              }
            }
          }
          if data.cell_styles
            .keys()
            .any(cell => {
              !data.rows.any(row => {
                data.columns.any(column => {
                  table_cell_id(table, row, column.id) == cell
                })
              })
            }) {
            return Some(
              "A table cell alignment must refer to an existing cell.",
            )
          }
          for row in data.rows {
            for column in data.columns {
              let cell = table_cell_id(table, row, column.id)
              if ids.contains(cell) {
                return Some("Table cell IDs must be unique.")
              }
              ids.insert(cell)
              if !data.cell_visible(row, column.id) {
                continue
              }
              let content = data.cell(table, row, column.id)
              // Tables contribute both a table and cell segment to leaf paths.
              if walk(content, depth + 2) is Some(error) {
                return Some(error)
              }
            }
          }
        }
        Quote(_, children) =>
          if walk(children, depth + 1) is Some(error) {
            return Some(error)
          }
        Text(_, kind, runs) => {
          if kind is Image(attrs) && !attrs.valid() {
            return Some("Invalid image attributes.")
          }
          if kind is Attachment(attrs) && !attrs.valid() {
            return Some("Invalid attachment attributes.")
          }
          if kind is MathBlock(source) &&
            (source.length() > 4096 || source.contains("\u0000")) {
            return Some("Invalid display math source.")
          }
          if kind.is_atomic() && !runs.is_empty() {
            return Some("An atomic block cannot contain text runs.")
          }
          if (
              kind is NestedList(_, depth) &&
              (depth < 1 || depth > max_list_depth)
            ) ||
            (
              kind.is_todo() &&
              (kind.list_depth() < 0 || kind.list_depth() > max_list_depth)
            ) {
            return Some("List nesting must be between 1 and 8 levels.")
          }
          if kind.todo_due() is Some(due) && !due.valid() {
            return Some("Invalid task deadline.")
          }
          if kind is Heading(level) && (level < 1 || level > 4) {
            return Some("Heading levels must be between 1 and 4.")
          }
          if kind.code_language() is Some(language) &&
            !is_code_language(language) {
            return Some("Unsupported code language.")
          }
          if !valid_code_filename(kind.code_filename()) {
            return Some("Invalid code filename.")
          }
          if !kind.code_height().valid() {
            return Some("Invalid code height.")
          }
          for run in runs {
            if (!kind.is_code() && run.text.contains("\n")) ||
              run.text.contains("\r") {
              return Some("Text runs cannot contain block separators.")
            }
            for mark in run.marks {
              if mark is Link(url) && !safe_link(url) {
                return Some("Links require an HTTP, HTTPS, or mailto URL.")
              }
              if mark is Math(id) && (id.is_empty() || id.length() > 128) {
                return Some("Invalid inline math identity.")
              }
            }
          }
        }
      }
    }
    None
  }
  walk(self.blocks, 0)
}

///|
fn normalize_marks(marks : Array[Mark]) -> Array[Mark] {
  let result : Array[Mark] = []
  for expected in [Bold, Italic, Underline, Strikethrough, Code] {
    if marks.contains(expected) {
      result.push(expected)
    }
  }
  let mut mention : Mention? = None
  let mut math : String? = None
  let mut link : String? = None
  let mut foreground : TextColor? = None
  let mut background : BackgroundColor? = None
  for mark in marks {
    if mark is Link(url) && safe_link(url) {
      link = Some(url)
    }
    if mark is Mention(value) && value.valid() {
      mention = Some(value)
    }
    if mark is Math(id) && !id.is_empty() && id.length() <= 128 {
      math = Some(id)
    }
    if mark is Foreground(color) {
      foreground = Some(color)
    }
    if mark is Background(color) {
      background = Some(color)
    }
  }
  if foreground is Some(color) {
    result.push(Foreground(color))
  }
  if background is Some(color) {
    result.push(Background(color))
  }
  if mention is Some(value) {
    result.push(Mention(value))
  } else {
    if !result.contains(Code) && math is Some(id) {
      result.push(Math(id))
    }
    if link is Some(url) {
      result.push(Link(url))
    }
  }
  result
}

///|
fn normalize_runs(runs : Array[Run]) -> Array[Run] {
  let result : Array[Run] = []
  for run in runs {
    if run.text.is_empty() {
      continue
    }
    let marks = normalize_marks(run.marks)
    if result.last() is Some(previous) && previous.marks == marks {
      result[result.length() - 1] = { text: previous.text + run.text, marks, }
    } else {
      result.push({ text: run.text, marks, })
    }
  }
  result
}

///|
fn copy_blocks(blocks : Array[Block]) -> Array[Block] {
  blocks.map(block => {
    match block {
      Text(id, kind, runs) =>
        Text(
          id,
          kind,
          if kind.is_code() {
            normalize_runs(runs.map(run => { text: run.text, marks: [], }))
          } else {
            normalize_runs(runs)
          },
        )
      Quote(id, children) => Quote(id, copy_blocks(children))
      Table(id, data) => Table(id, data.map_cells(id, copy_blocks))
    }
  })
}

///|
pub fn Document::copy(self : Document) -> Document {
  { blocks: copy_blocks(self.blocks), }
}

///|
pub fn Document::leaves(self : Document) -> Array[Leaf] {
  let output : Array[Leaf] = []
  let mut offset = 0
  fn walk(blocks : Array[Block]) {
    for block in blocks {
      match block {
        Quote(_, children) => walk(children)
        Table(id, data) => walk(data.children(id))
        Text(id, kind, runs) => {
          // Atomic blocks occupy one logical input position, never shared text.
          let text = if kind.is_atomic() {
            "\uFFFC"
          } else {
            runs.map(run => run.text).join("")
          }
          output.push({ id, kind, runs, start: offset, text, })
          offset = offset + text.length() + 1
        }
      }
    }
  }
  walk(self.blocks)
  output
}

///|
pub fn Document::plain_text(self : Document) -> String {
  self.leaves().map(leaf => leaf.text).join("\n")
}

///|
pub fn Document::point_at(self : Document, offset : Int32) -> Point {
  let leaves = self.leaves()
  let mut remaining = offset.max(0)
  for leaf in leaves {
    if remaining <= leaf.text.length() {
      return { block: leaf.id, offset: boundary(leaf.text, remaining), }
    }
    remaining = remaining - leaf.text.length() - 1
  }
  let last = leaves[leaves.length() - 1]
  { block: last.id, offset: last.text.length(), }
}

///|
pub fn Document::offset_of(self : Document, point : Point) -> Int32 {
  for leaf in self.leaves() {
    if leaf.id == point.block {
      return leaf.start + boundary(leaf.text, point.offset)
    }
  }
  0
}

///|
// Browser offsets are UTF-16; never split a surrogate pair in a transaction.
fn boundary(text : String, offset : Int32) -> Int32 {
  let offset = offset.max(0).min(text.length())
  if offset > 0 &&
    offset < text.length() &&
    text[offset - 1].to_int() >= 0xD800 &&
    text[offset - 1].to_int() <= 0xDBFF &&
    text[offset].to_int() >= 0xDC00 &&
    text[offset].to_int() <= 0xDFFF {
    offset - 1
  } else {
    offset
  }
}

///|
fn slice_runs(runs : Array[Run], start : Int32, end : Int32) -> Array[Run] {
  let result : Array[Run] = []
  let mut offset = 0
  for run in runs {
    let left = (start - offset).max(0).min(run.text.length())
    let right = (end - offset).max(0).min(run.text.length())
    if right > left {
      result.push({
        text: run.text[left:right].to_owned(),
        marks: run.marks.copy(),
      })
    }
    offset = offset + run.text.length()
  }
  result
}

///|
fn marks_at(doc : Document, point : Point, after? : Bool) -> Array[Mark] {
  guard doc.block(point.block) is Some(Text(_, _, runs)) else { return [] }
  if point.offset == 0 && after == Some(false) {
    return []
  }
  let mut end = 0
  for index, run in runs {
    end += run.text.length()
    if point.offset < end || (point.offset == end && after != Some(true)) {
      let marks = run.without_mention().marks
      if point.offset == end {
        return marks.filter(mark => {
          !(mark is Math(_)) ||
          runs
          .get(index + 1)
          .map(next => next.marks.contains(mark))
          .unwrap_or(false)
        })
      }
      return marks
    }
  }
  []
}

///|
/// A code span continues across changes to its other marks.
pub fn inline_code_spans(runs : Array[Run]) -> Array[(Int32, Int32)] {
  let spans = []
  let mut offset = 0
  for run in runs {
    let end = offset + run.text.length()
    if end > offset && run.marks.contains(Code) {
      match spans.last() {
        Some((start, previous_end)) if previous_end == offset =>
          spans[spans.length() - 1] = (start, end)
        _ => spans.push((offset, end))
      }
    }
    offset = end
  }
  spans
}

///|
/// Adjacent math runs remain one formula when their other formatting differs.
pub fn inline_math_spans(runs : Array[Run]) -> Array[(Int32, Int32)] {
  let spans = []
  let mut offset = 0
  let mut previous_math = None
  for run in runs {
    let end = offset + run.text.length()
    let math = run.marks.iter().find_first(mark => mark is Math(_))
    if end > offset && math is Some(_) {
      match spans.last() {
        Some((start, previous_end)) if previous_end == offset &&
          previous_math == math => spans[spans.length() - 1] = (start, end)
        _ => spans.push((offset, end))
      }
    }
    previous_math = math
    offset = end
  }
  spans
}

///|
pub fn State::new(
  document : Document,
  read_only~ : Bool = false,
  prefix~ : String = "local",
) -> Result[State, String] {
  if document.validate() is Some(error) {
    return Err(error)
  }
  let document = document.copy().normalize_lists()
  let point = document.point_at(0)
  Ok({
    current: {
      document,
      selection: { anchor: point, focus: point, },
      marks: [],
    },
    operations: [],
    composing: false,
    next_id: 1,
    prefix,
    read_only,
    selected_empty_code: None,
    empty_inline_codes: [],
    empty_inline_code_side: None,
  })
}

///|
pub fn Document::quote_paths(self : Document) -> Map[String, Array[String]] {
  let paths : Map[String, Array[String]] = Map([])
  fn walk(blocks : Array[Block], ancestors : Array[String]) {
    for block in blocks {
      match block {
        Text(id, _, _) => paths[id] = ancestors.copy()
        Quote(id, children) => {
          let next = ancestors.copy()
          next.push(id)
          walk(children, next)
        }
        Table(id, data) =>
          for row in data.rows {
            for column in data.columns {
              if !data.cell_visible(row, column.id) {
                continue
              }
              walk(
                data.cell(id, row, column.id),
                [..ancestors, id, table_cell_id(id, row, column.id)],
              )
            }
          }
      }
    }
  }
  walk(self.blocks, [])
  paths
}
