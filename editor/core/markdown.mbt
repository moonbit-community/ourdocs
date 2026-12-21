///|
/// One input produces literal text first, then an optional reversible rule.
/// The adapter commits these stages as distinct undo items without snapshots.
pub fn State::input_steps(
  self : State,
  command : Command,
  markdown~ : Bool = true,
) -> Array[State] {
  guard markdown else { return [self.apply_literal(command)] }
  let input : (Int32, Int32, String)? = match command {
    Insert(text) => {
      let (start, end) = selected_bounds(self.current)
      Some((start, end, text))
    }
    InputText(start, end, text) => Some((start, end, text))
    _ => None
  }
  guard input is Some((start, end, text)) &&
    !self.read_only &&
    !self.composing &&
    !(self.empty_inline_code_side is Some(Inside | Selected)) &&
    start == end &&
    [" ", "\n", "*", "_", "~", "`", ")", "$"].contains(text) else {
    return [self.apply_literal(command)]
  }
  let doc = self.current.document
  let point = doc.point_at(start)
  guard doc.offset_of(point) == start else {
    return [self.apply_literal(command)]
  }
  let leaf = doc
    .leaves()
    .iter()
    .find_first(leaf => leaf.id == point.block)
    .unwrap()
  guard !leaf.kind.is_atomic() && !leaf.kind.is_code() else {
    return [self.apply_literal(command)]
  }
  let rule = markdown_block_rule(self, leaf, point.offset, text)
  if rule is None &&
    (
      text.length() != 1 ||
      ![42, 95, 96, 126, 41, 36].contains(text.unsafe_get(0).to_int())
    ) {
    return [self.apply_literal(command)]
  }
  let raw = replace_text(self, start, end, text)
  let converted = match rule {
    Some(rule) => markdown_block(raw, leaf, point.offset, text, rule)
    None => markdown_inline(raw, text)
  }
  if converted.operations.is_empty() {
    [raw]
  } else {
    [raw, converted]
  }
}

///|
pub fn State::apply(self : State, command : Command) -> State {
  let steps = self.input_steps(command)
  let result = steps.last().unwrap()
  {
    ..result,
    operations: steps.fold(init=[], (operations, step) => {
      operations.append(step.operations)
      operations
    }),
  }
}

///|
priv enum MarkdownBlockRule {
  Kind(TextKind)
  QuoteRule
  DividerRule
}

///|
fn markdown_block_rule(
  state : State,
  leaf : Leaf,
  offset : Int32,
  text : String,
) -> MarkdownBlockRule? {
  guard (
      leaf.kind == Paragraph ||
      leaf.kind is Heading(_) ||
      (leaf.kind.is_list() && !leaf.kind.is_todo())
    ) &&
    (text == " " || text == "\n") &&
    offset <= 32 else {
    return None
  }
  if markdown_marked(leaf, 0, offset) {
    return None
  }
  let prefix = leaf.text[:offset].to_owned()
  if text == " " {
    if prefix == "[ ]" || prefix == "[x]" {
      return Some(Kind(Todo(prefix == "[x]", leaf.kind.list_depth())))
    }
    let heading : TextKind? = match prefix {
      "#" => Some(Heading(1))
      "##" => Some(Heading(2))
      "###" => Some(Heading(3))
      "####" => Some(Heading(4))
      _ => None
    }
    if (leaf.kind == Paragraph || leaf.kind is Heading(_)) &&
      heading is Some(kind) &&
      kind != leaf.kind {
      return Some(Kind(kind))
    }
  }
  if leaf.kind != Paragraph {
    return None
  }
  if text == " " {
    let rule : MarkdownBlockRule? = match prefix {
      ">" =>
        if state.current.document.quote_paths()[leaf.id].length() < 32 {
          Some(QuoteRule)
        } else {
          None
        }
      "-" | "*" | "+" => Some(Kind(BulletedList))
      "1." | "a." | "i." => Some(Kind(NumberedList))
      "---" | "***" | "___" if offset == leaf.text.length() => Some(DividerRule)
      _ => None
    }
    return rule
  }
  if text == "\n" && offset == leaf.text.length() {
    if ["---", "***", "___"].contains(prefix) {
      return Some(DividerRule)
    }
    if prefix.has_prefix("```") {
      let language = normalize_code_language(prefix[3:].to_owned())
      if language is Some(language) {
        return Some(Kind(CodeBlock(language)))
      }
    }
  }
  None
}

///|
fn markdown_block(
  raw : State,
  leaf : Leaf,
  offset : Int32,
  text : String,
  rule : MarkdownBlockRule,
) -> State {
  // Rejoin the literal Enter split before conversion; undo restores the marker
  // plus trigger, and redo replays the same CRDT edits and stable identities.
  let removed = replace_text(
    raw,
    leaf.start,
    leaf.start + offset + text.length(),
    "",
  )
  let selected = {
    ..removed,
    current: select(removed.current, leaf.start, leaf.start),
  }
  let next = match rule {
    Kind(kind) => selected.apply_literal(SetKind(kind))
    DividerRule => insert_divider(selected)
    QuoteRule => markdown_quote(selected, leaf.id)
  }
  {
    ..next,
    current: { ..next.current, marks: [], },
    operations: [..removed.operations, ..next.operations],
  }
}

///|
fn markdown_quote(state : State, id : String) -> State {
  let before = state.current.document
  let (quote, counter) = fresh_id(before, state.next_id, state.prefix)
  fn walk(blocks : Array[Block]) -> Array[Block] {
    blocks.map(block => {
      match block {
        Text(key, _, _) if key == id => Quote(quote, [block])
        Quote(key, children) => Quote(key, walk(children))
        Table(key, data) => Table(key, data.map_cells(key, walk))
        _ => block
      }
    })
  }
  let document : Document = { blocks: walk(before.blocks), }
  record(
    state,
    { ..state.current, document, },
    counter,
    path_operations(before, document),
  )
}

///|
priv struct MarkdownInlineRule {
  start : Int32
  content_start : Int32
  content_end : Int32
  end : Int32
  mark : Mark
}

///|
fn markdown_space(ch : UInt16) -> Bool {
  ch == 32 ||
  ch == 9 ||
  ch == 10 ||
  ch == 13 ||
  ch == 0x2028 ||
  ch == 0xA0 ||
  ch == 0x3000
}

///|
fn markdown_escaped(text : String, at : Int32) -> Bool {
  let mut count = 0
  let mut i = at - 1
  while i >= 0 && text.unsafe_get(i) == 92 {
    count += 1
    i -= 1
  }
  count % 2 == 1
}

///|
fn markdown_boundary(text : String, at : Int32) -> Bool {
  if at == 0 {
    return true
  }
  let ch = text.unsafe_get(at - 1)
  markdown_space(ch) ||
  [
    40, 91, 123, 34, 39, 62, 58, 59, 44, 46, 33, 63, 0x3001, 0x3002, 0xFF08, 0x3010,
  ].contains(ch.to_int())
}

///|
fn markdown_marked(leaf : Leaf, from : Int32, to : Int32) -> Bool {
  slice_runs(leaf.runs, from, to).any(run => {
    run.marks.any(mark => mark is (Code | Link(_) | Math(_) | Mention(_)))
  })
}

///|
fn markdown_math_opener(leaf : Leaf, line : Int32, end : Int32) -> Int32? {
  let text = leaf.text
  for start = end - 1; start >= line; start = start - 1 {
    if text.unsafe_get(start) != 36 || markdown_escaped(text, start) {
      continue
    }
    if start + 1 < end &&
      text.unsafe_get(start + 1) != 36 &&
      (start == 0 || text.unsafe_get(start - 1) != 36) &&
      !markdown_space(text.unsafe_get(start + 1)) &&
      !markdown_marked(leaf, start, end) {
      return Some(start)
    }
    return None
  }
  None
}

///|
fn markdown_inline_rule(
  leaf : Leaf,
  end : Int32,
  inserted : String,
) -> MarkdownInlineRule? {
  let text = leaf.text
  guard end > 0 && end <= text.length() else { return None }
  let last = text.unsafe_get(end - 1)
  guard [42, 95, 96, 126, 41, 36].contains(last.to_int()) &&
    inserted.length() == 1 else {
    return None
  }
  if markdown_escaped(text, end - 1) {
    return None
  }
  let line = {
    let mut start = end - 1
    while start > (end - 4096).max(0) && text.unsafe_get(start - 1) != 0x2028 {
      start -= 1
    }
    start.max(end - 4096)
  }
  if last == 36 {
    let close = end - 1
    if (close > line && text.unsafe_get(close - 1) == 36) ||
      (end < text.length() && text.unsafe_get(end) == 36) {
      return None
    }
    if close > line &&
      !markdown_space(text.unsafe_get(close - 1)) &&
      markdown_math_opener(leaf, line, close) is Some(start) &&
      !markdown_marked(leaf, close, end) {
      return Some({
        start,
        content_start: start + 1,
        content_end: close,
        end,
        mark: Math(""),
      })
    }
    return None
  }
  if markdown_math_opener(leaf, line, end) is Some(_) {
    return None
  }
  if last == 41 {
    let mut middle = end - 2
    while middle >= line {
      if text.unsafe_get(middle) == 93 &&
        middle + 1 < end &&
        text.unsafe_get(middle + 1) == 40 &&
        !markdown_escaped(text, middle) {
        break
      }
      middle -= 1
    }
    if middle > line && middle + 2 < end - 1 {
      let url = text[middle + 2:end - 1].to_owned()
      if safe_link(url) &&
        !url.contains(" ") &&
        !url.contains("\t") &&
        !url.contains("(") &&
        !url.contains(")") {
        let mut start = middle - 1
        while start >= line {
          if text.unsafe_get(start) == 91 && !markdown_escaped(text, start) {
            if start > 0 &&
              text.unsafe_get(start - 1) == 33 &&
              !markdown_escaped(text, start - 1) {
              return None
            }
            if middle > start + 1 && !markdown_marked(leaf, start, end) {
              return Some({
                start,
                content_start: start + 1,
                content_end: middle,
                end,
                mark: Link(url),
              })
            }
            break
          }
          if text.unsafe_get(start) == 93 {
            break
          }
          start -= 1
        }
      }
    }
    return None
  }
  if last == 96 && end >= line + 2 && text.unsafe_get(end - 2) == last {
    let start = end - 2
    // At the start of a line the pair is still a possible fence prefix.
    if start > line &&
      text.unsafe_get(start - 1) != last &&
      (end == text.length() || text.unsafe_get(end) != last) &&
      !markdown_escaped(text, start) &&
      !markdown_marked(leaf, start, end) {
      return Some({
        start,
        content_start: start + 1,
        content_end: start + 1,
        end,
        mark: Code,
      })
    }
    return None
  }
  let mut width = 1
  if last != 96 && end >= 2 && text.unsafe_get(end - 2) == last {
    width = 2
  }
  if (last == 126 && width != 2) ||
    (end > width && text.unsafe_get(end - width - 1) == last) {
    return None
  }
  let close = end - width
  if markdown_escaped(text, close) {
    return None
  }
  if close <= line || markdown_space(text.unsafe_get(close - 1)) {
    return None
  }
  let mut start = close - width - 1
  while start >= line {
    if text.unsafe_get(start) == last {
      let marker = text[start:start + width].to_owned()
      let expected = if last == 42 {
        "*"
      } else if last == 95 {
        "_"
      } else if last == 126 {
        "~"
      } else {
        "`"
      }
      if marker == expected.repeat(width) &&
        !markdown_escaped(text, start) &&
        markdown_boundary(text, start) &&
        start + width < close &&
        !markdown_space(text.unsafe_get(start + width)) &&
        text.unsafe_get(start + width) != last &&
        !markdown_marked(leaf, start, end) {
        let content = text[start + width:close].to_owned()
        if !content.contains(expected) {
          return Some({
            start,
            content_start: start + width,
            content_end: close,
            end,
            mark: if last == 96 {
              Code
            } else if last == 126 {
              Strikethrough
            } else if width == 2 {
              Bold
            } else {
              Italic
            },
          })
        }
      }
    }
    start -= 1
  }
  None
}

///|
fn markdown_inline(state : State, inserted : String) -> State {
  let point = state.current.selection.focus
  let leaf = state.current.document
    .leaves()
    .iter()
    .find_first(leaf => leaf.id == point.block)
    .unwrap()
  guard markdown_inline_rule(leaf, point.offset, inserted) is Some(rule) else {
    return { ..state, operations: [], }
  }
  let original_marks = state.current.marks
  let (mark, next_id) = if rule.mark is Math(_) {
    (Math("\{state.prefix}:math:\{state.next_id}"), state.next_id + 1)
  } else {
    (rule.mark, state.next_id)
  }
  if rule.content_start == rule.content_end {
    let emptied = replace_text(
      state,
      leaf.start + rule.start,
      leaf.start + rule.end,
      "",
    )
    return emptied.open_empty_inline_code(
      emptied.current.selection.focus,
      original_marks,
    )
  }
  let suffix = replace_text(
    state,
    leaf.start + rule.content_end,
    leaf.start + rule.end,
    "",
  )
  let prefix = replace_text(
    suffix,
    leaf.start + rule.start,
    leaf.start + rule.content_start,
    "",
  )
  let start = leaf.start + rule.start
  let end = start + rule.content_end - rule.content_start
  let selected = { ..prefix, current: select(prefix.current, start, end), }
  let formatted = format(selected, mark, false, enable=true)
  let point = formatted.current.document.point_at(end)
  {
    ..formatted,
    next_id,
    current: {
      ..formatted.current,
      selection: { anchor: point, focus: point, },
      marks: original_marks.filter(original => !same_mark(original, mark)),
    },
    operations: [
      ..suffix.operations,
      ..prefix.operations,
      ..formatted.operations,
    ],
  }
}
