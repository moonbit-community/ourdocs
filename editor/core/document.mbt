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
        Text(id, _, _) | Quote(id, _) => id
      }
      if id.is_empty() || ids.contains(id) {
        return Some("Block IDs must be nonempty and unique.")
      }
      ids.add(id)
      match block {
        Quote(_, children) =>
          if walk(children, depth + 1) is Some(error) {
            return Some(error)
          }
        Text(_, kind, runs) => {
          if kind is Image(attrs) && !attrs.valid() {
            return Some("Invalid image attributes.")
          }
          if kind.is_atomic() && !runs.is_empty() {
            return Some("An atomic block cannot contain text runs.")
          }
          if kind is NestedList(_, depth) &&
            (depth < 1 || depth > max_list_depth) {
            return Some("List nesting must be between 1 and 8 levels.")
          }
          if kind is Heading(level) && (level < 1 || level > 3) {
            return Some("Heading levels must be between 1 and 3.")
          }
          if kind is CodeBlock(language) && !code_languages.contains(language) {
            return Some("Unsupported code language.")
          }
          for run in runs {
            if (!(kind is CodeBlock(_)) && run.text.contains("\n")) ||
              run.text.contains("\r") {
              return Some("Text runs cannot contain block separators.")
            }
            for mark in run.marks {
              if mark is Link(url) && !safe_link(url) {
                return Some("Links require an HTTP, HTTPS, or mailto URL.")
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
  for expected in [Bold, Italic, Underline, Code] {
    if marks.contains(expected) {
      result.push(expected)
    }
  }
  let mut link : String? = None
  let mut foreground : TextColor? = None
  let mut background : BackgroundColor? = None
  for mark in marks {
    if mark is Link(url) && safe_link(url) {
      link = Some(url)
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
  if link is Some(url) {
    result.push(Link(url))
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
          if kind is CodeBlock(_) {
            normalize_runs(runs.map(run => { text: run.text, marks: [], }))
          } else {
            normalize_runs(runs)
          },
        )
      Quote(id, children) => Quote(id, copy_blocks(children))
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
fn marks_at(doc : Document, point : Point) -> Array[Mark] {
  for leaf in doc.leaves() {
    if leaf.id == point.block {
      let mut offset = 0
      for run in leaf.runs {
        if point.offset <= offset + run.text.length() {
          return run.marks.copy()
        }
        offset = offset + run.text.length()
      }
    }
  }
  []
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
      }
    }
  }
  walk(self.blocks, [])
  paths
}
