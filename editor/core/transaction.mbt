///|
fn selected_bounds(snapshot : Snapshot) -> (Int32, Int32) {
  let a = snapshot.document.offset_of(snapshot.selection.anchor)
  let b = snapshot.document.offset_of(snapshot.selection.focus)
  (a.min(b), a.max(b))
}

///|
fn select(
  snapshot : Snapshot,
  anchor : Int32,
  focus : Int32,
  whole_code~ : Bool = false,
) -> Snapshot {
  let selection = snap_selection(
    snapshot.document,
    {
      anchor: snapshot.document.point_at(anchor),
      focus: snapshot.document.point_at(focus),
    },
    whole_code~,
  )
  {
    ..snapshot,
    selection,
    marks: marks_at(snapshot.document, selection.focus),
  }
}

///|
fn inline_code_boundary_marks(
  document : Document,
  point : Point,
) -> (Array[Mark], Array[Mark])? {
  let before = marks_at(document, point, after=false)
  let after = marks_at(document, point, after=true)
  if before.contains(Code) == after.contains(Code) {
    None
  } else {
    Some((before, after))
  }
}

///|
fn State::empty_inline_code_at(self : State, point : Point) -> EmptyInlineCode? {
  self.empty_inline_codes.iter().find_first(code => code.point == point)
}

///|
fn State::select_empty_inline_code(
  self : State,
  side : EmptyInlineCodeSide,
) -> State {
  let { document, selection, .. } = self.current
  guard selection.anchor == selection.focus &&
    self.empty_inline_code_at(selection.focus) is Some(code) else {
    return { ..self, empty_inline_code_side: None, }
  }
  let marks = match side {
    Before => marks_at(document, code.point, after=false)
    After => marks_at(document, code.point, after=true)
    Inside | Selected => code.marks
  }
  {
    ..self,
    empty_inline_code_side: Some(side),
    current: { ..self.current, marks, },
  }
}

///|
/// Restore a local inline code element and enter it if it is at the caret.
pub fn State::open_empty_inline_code(
  self : State,
  point : Point,
  marks : Array[Mark],
) -> State {
  let state = {
    ..self,
    empty_inline_codes: [
      { point, marks: update_marks(marks, Code, false), },
      ..self.empty_inline_codes.filter(code => code.point != point),
    ],
  }.reconcile_empty_inline_codes()
  if self.current.selection == { anchor: point, focus: point, } {
    state.select_empty_inline_code(Inside)
  } else {
    state
  }
}

///|
fn State::remove_empty_inline_code(self : State) -> State {
  let point = self.current.selection.focus
  {
    ..self,
    empty_inline_code_side: None,
    empty_inline_codes: self.empty_inline_codes.filter(code => {
      code.point != point
    }),
    current: {
      ..self.current,
      marks: marks_at(self.current.document, point, after=false),
    },
  }
}

///|
fn State::reconcile_empty_inline_codes(self : State) -> State {
  if self.empty_inline_codes.is_empty() && self.empty_inline_code_side is None {
    return self
  }
  let { document, selection, .. } = self.current
  let codes : Array[EmptyInlineCode] = []
  for code in self.empty_inline_codes {
    if document.block(code.point.block) is Some(Text(_, kind, runs)) &&
      kind.supports_inline_formatting() &&
      code.point.offset <=
      runs.fold(init=0, (length, run) => length + run.text.length()) &&
      snap_selection_point(document, code.point, 0) == code.point &&
      !codes.any(other => other.point == code.point) {
      codes.push(code)
    }
  }
  let state = { ..self, empty_inline_codes: codes, }
  if selection.anchor == selection.focus &&
    state.empty_inline_code_at(selection.focus) is Some(_) {
    if self.empty_inline_code_side is None {
      state.select_empty_inline_code(Before)
    } else {
      state
    }
  } else if self.empty_inline_code_side is Some(_) {
    {
      ..state,
      empty_inline_code_side: None,
      current: { ..self.current, marks: marks_at(document, selection.focus), },
    }
  } else {
    state
  }
}

///|
fn record(
  state : State,
  snapshot : Snapshot,
  next_id : Int32,
  operations : Array[Operation],
) -> State {
  let next : State = {
    ..state,
    current: { ..snapshot, document: snapshot.document.normalize_lists(), },
    next_id,
    operations,
  }
  next.reconcile_empty_inline_codes()
}

///|
fn fresh_id(doc : Document, next : Int32, prefix : String) -> (String, Int32) {
  let ids : Set[String] = Set([])
  fn walk(blocks : Array[Block]) {
    for block in blocks {
      match block {
        Text(id, _, _) => ids.insert(id)
        Table(id, data) => {
          ids.insert(id)
          walk(data.children(id))
        }
        Quote(id, children) => {
          ids.insert(id)
          walk(children)
        }
      }
    }
  }
  walk(doc.blocks)
  let mut n = next
  while ids.contains("\{prefix}:\{n}") {
    n = n + 1
  }
  ("\{prefix}:\{n}", n + 1)
}

///|
fn replace_blocks(
  blocks : Array[Block],
  anchor : String,
  removed : Set[String],
  replacements : Array[Block],
) -> Array[Block] {
  let result : Array[Block] = []
  for block in blocks {
    match block {
      Text(id, _, _) =>
        if id == anchor {
          result.append(replacements)
        } else if !removed.contains(id) {
          result.push(block)
        }
      Table(id, data) =>
        result.push(
          Table(
            id,
            data.map_cells(id, children => {
              let rest = replace_blocks(children, anchor, removed, replacements)
              if rest.is_empty() {
                [Block::paragraph(anchor, "")]
              } else {
                rest
              }
            }),
          ),
        )
      Quote(id, children) => {
        let children = replace_blocks(children, anchor, removed, replacements)
        if !children.is_empty() {
          result.push(Quote(id, children))
        }
      }
    }
  }
  result
}

///|
fn clear_selected_document(state : State, start : Int32, end : Int32) -> State? {
  let doc = state.current.document
  guard doc.blocks.length() > 1 &&
    start == 0 &&
    end > 0 &&
    end == doc.plain_text().length() else {
    return None
  }
  let tables = doc.table_definitions()
  guard !tables.is_empty() else { return None }
  let inserted = insert_sibling(state, doc.blocks[0].id(), Paragraph, false)
  let paragraph = inserted.current.document.blocks[0]
  let operations = inserted.operations.copy()
  for table, _ in tables {
    operations.push(EditTable(table, Remove))
  }
  for leaf in doc.leaves() {
    operations.push(RemoveTextBlock(leaf.id))
  }
  Some({
    ..inserted,
    current: { ..inserted.current, document: { blocks: [paragraph], }, },
    operations,
  })
}

///|
fn marks_at_link_boundary(
  marks : Array[Mark],
  runs : Array[Run],
  offset : Int32,
) -> Array[Mark] {
  guard marks.iter().find_first(mark => mark is Link(_)) is Some(link) else {
    return marks
  }
  let mut end = 0
  for index, run in runs {
    end += run.text.length()
    if end < offset {
      continue
    }
    if end == offset && run.marks.contains(link) {
      let next = runs[index + 1:].iter().find_first(run => !run.text.is_empty())
      // A change in formatting within the same URL does not end the link.
      if !(next is Some(run) && run.marks.contains(link)) {
        return marks.filter(mark => mark != link)
      }
    }
    break
  }
  marks
}

///|
fn rebase_empty_inline_codes(
  state : State,
  document : Document,
  removed : Set[String],
  start : Int32,
  end : Int32,
  inserted : Int32,
) -> Array[EmptyInlineCode] {
  let focus = state.current.selection.focus
  state.empty_inline_codes.filter_map(code => {
    if !removed.contains(code.point.block) {
      return Some(code)
    }
    let at = state.current.document.offset_of(code.point)
    let next = if at == start && start == end {
      match state.empty_inline_code_side {
        Some(Inside | Selected) if code.point == focus => return None
        Some(Before) if code.point == focus => start + inserted
        _ => start
      }
    } else if at <= start {
      return Some(code)
    } else if at < end {
      return None
    } else {
      at + inserted - (end - start)
    }
    Some({ ..code, point: document.point_at(next), })
  })
}

///|
fn replace_text(
  state : State,
  start : Int32,
  end : Int32,
  value : String,
  parts? : Array[String],
  preserve_empty_code~ : Bool = false,
  insert_marks? : Array[Mark],
  split_heading~ : Bool = false,
) -> State {
  let doc = state.current.document
  let { anchor: left, focus: right, } = snap_selection(doc, {
    anchor: doc.point_at(start.min(end)),
    focus: doc.point_at(start.max(end)),
  })
  let start = doc.offset_of(left)
  let end = doc.offset_of(right)
  // The complete document can be replaced; partial ranges may not cross cells.
  if clear_selected_document(state, start, end) is Some(cleared) {
    let next = replace_text(cleared, 0, 0, value, parts?)
    return { ..next, operations: [..cleared.operations, ..next.operations], }
  }
  if left.block != right.block &&
    (
      doc.table_location(left.block) is Some(_) ||
      doc.table_location(right.block) is Some(_)
    ) &&
    doc.table_location(left.block) != doc.table_location(right.block) {
    return state
  }
  if start == end && value.is_empty() && parts.unwrap_or([]).length() <= 1 {
    return state
  }
  let leaves = doc.leaves()
  let first = leaves.filter(leaf => leaf.id == left.block)[0]
  let last = leaves.filter(leaf => leaf.id == right.block)[0]
  // A half-open range may touch an atom without selecting its input unit.
  if first.kind.is_atomic() && left.offset == 1 && left.block != right.block {
    let next = leaves[leaves.filter(leaf => leaf.start <= first.start).length()]
    return replace_text(state, next.start, end, value, parts?)
  }
  if last.kind.is_atomic() && right.offset == 0 && left.block != right.block {
    let previous = leaves[leaves
      .filter(leaf => leaf.start < last.start)
      .length() -
      1]
    return replace_text(
      state,
      start,
      previous.start + previous.text.length(),
      value,
      parts?,
    )
  }
  if value.is_empty() &&
    first.kind.is_atomic() &&
    left.block == right.block &&
    left.offset == 0 &&
    right.offset == 1 {
    return delete_block(state, first.id)
  }
  let selection = state.current.selection
  // A nonempty replacement between code endpoints retains the source kind,
  // including typing immediately after converting several selected blocks.
  let selected_code = first.kind.is_code() &&
    left.block != right.block &&
    left.offset == 0 &&
    (value.is_empty() || !last.kind.is_code()) &&
    (
      (selection.anchor == left && selection.focus == right) ||
      (selection.focus == left && selection.anchor == right)
    )
  if first.kind.is_atomic() || selected_code {
    let selected = { ..state, current: select(state.current, start, end), }
    if start == end && !value.is_empty() {
      let paragraph = insert_sibling(
        selected,
        first.id,
        Paragraph,
        left.offset == 1,
      )
      let at = paragraph.current.document.offset_of(
        paragraph.current.selection.focus,
      )
      let next = replace_text(paragraph, at, at, value, parts?)
      return {
        ..next,
        operations: [..paragraph.operations, ..next.operations],
      }
    }
    let paragraph = block_to_paragraph(selected, first.id)
    let (a, b) = selected_bounds(paragraph.current)
    let next = replace_text(paragraph, a, b, value, parts?)
    return { ..next, operations: [..paragraph.operations, ..next.operations], }
  }
  let removed : Set[String] = Set([])
  for leaf in leaves {
    if leaf.start >= first.start && leaf.start <= last.start {
      removed.insert(leaf.id)
    }
  }
  let normalized = value
    .replace_all(old="\r\n", new="\n")
    .replace_all(old="\r", new="\n")
  let parts = parts.unwrap_or(
    if first.kind.is_code() {
      [normalized]
    } else {
      normalized
      .replace_all(old="\r\n", new="\n")
      .replace_all(old="\r", new="\n")
      .split("\n")
      .to_array()
      .map(part => part.to_owned())
    },
  )
  let inserted = parts.join("\n")
  let empties_inline_code = preserve_empty_code &&
    inserted.is_empty() &&
    left.block == right.block &&
    inline_code_spans(first.runs).contains((left.offset, right.offset))
  let typing_marks = if insert_marks is Some(marks) {
    marks
  } else if empties_inline_code {
    marks_at(doc, right)
  } else if inserted.is_empty() &&
    left != right &&
    state.current.marks.contains(Code) &&
    !marks_at(doc, left, after=false).contains(Code) &&
    !marks_at(doc, right, after=true).contains(Code) {
    state.current.marks.filter(mark => mark != Code)
  } else if left == right {
    marks_at_link_boundary(state.current.marks, first.runs, left.offset)
  } else {
    state.current.marks
  }
  let marks = if first.kind.is_code() { [] } else { typing_marks.copy() }
  let keep_heading = split_heading &&
    first.kind is Heading(_) &&
    left.block == right.block &&
    right.offset < first.text.length()
  let replacements : Array[Block] = []
  let new_ids : Array[String] = []
  let mut next_id = state.next_id
  for index, part in parts {
    let (id, next) = if index == 0 {
      (first.id, next_id)
    } else {
      let (id, next) = fresh_id(doc, next_id, state.prefix)
      new_ids.push(id)
      (id, next)
    }
    next_id = next
    let runs : Array[Run] = if index == 0 {
      slice_runs(first.runs, 0, left.offset)
    } else {
      []
    }
    if !part.is_empty() {
      runs.push({ text: part, marks, })
    }
    if index == parts.length() - 1 {
      runs.append(slice_runs(last.runs, right.offset, last.text.length()))
    }
    replacements.push(
      Text(
        id,
        if index == 0 || keep_heading {
          first.kind
        } else {
          first.kind.continuation_kind()
        },
        normalize_runs(
          if first.kind.is_code() {
            runs.map(run => { text: run.text, marks: [], })
          } else {
            runs.map(run => {
              ..run,
              text: run.text.replace_all(old="\n", new="\u2028"),
            })
          },
        ),
      ),
    )
  }
  let document = {
    blocks: replace_blocks(doc.blocks, first.id, removed, replacements),
  }
  let point = document.point_at(start + inserted.length())
  let rebased = rebase_empty_inline_codes(
    state,
    document,
    removed,
    start,
    end,
    inserted.length(),
  )
  let side = if empties_inline_code {
    Some(Inside)
  } else if state.current.selection.focus == left ||
    state.current.selection.focus == right {
    match state.empty_inline_code_side {
      Some(Before | After) as side if rebased.any(code => code.point == point) =>
        side
      _ => None
    }
  } else {
    None
  }
  let replacement : Operation = if first.kind.is_code() ||
    parts.any(part => part.contains("\n")) {
    ReplaceParts(left, right, parts, marks, new_ids)
  } else {
    ReplaceRange(left, right, inserted, marks, new_ids)
  }
  let operations = [replacement]
  if keep_heading && new_ids is [id] {
    operations.push(SetBlockKind(id, first.kind))
  }
  let next = record(
    { ..state, empty_inline_codes: rebased, empty_inline_code_side: side, },
    {
      document,
      selection: { anchor: point, focus: point, },
      marks: typing_marks,
    },
    next_id,
    operations,
  )
  if empties_inline_code {
    next.open_empty_inline_code(point, typing_marks)
  } else {
    next
  }
}

///|
fn selected_ids(snapshot : Snapshot) -> Set[String] {
  let (start, end) = selected_bounds(snapshot)
  let ids : Set[String] = Set([])
  for leaf in snapshot.document.leaves() {
    if start == end {
      if leaf.id == snapshot.selection.focus.block {
        ids.insert(leaf.id)
      }
    } else if leaf.start < end && leaf.start + leaf.text.length() >= start {
      ids.insert(leaf.id)
    }
  }
  ids
}

///|
fn set_kind(
  blocks : Array[Block],
  ids : Set[String],
  kind : TextKind,
  preserve_code_metadata~ : Bool = true,
) -> Array[Block] {
  blocks.map(block => {
    match block {
      Text(id, previous, runs) =>
        Text(
          id,
          if ids.contains(id) {
            if kind.is_list() &&
              previous.is_list() &&
              !(kind is NestedList(_, _)) &&
              !(kind.is_todo() && kind.list_depth() > 0) {
              kind.with_list_depth(previous.list_depth())
            } else if preserve_code_metadata &&
              kind is CodeBlock(language) &&
              previous.is_code() {
              code_kind(
                language,
                previous.code_filename(),
                height=previous.code_height(),
                display=previous.code_display(),
              )
            } else {
              kind
            }
          } else {
            previous
          },
          if ids.contains(id) && kind.is_code() {
            runs.map(run => {
              text: if previous.is_code() {
                run.text
              } else {
                run.text.replace_all(old="\u2028", new="\n")
              },
              marks: [],
            })
          } else if ids.contains(id) && previous.is_code() {
            runs.map(run => {
              ..run,
              text: run.text.replace_all(old="\n", new="\u2028"),
            })
          } else {
            runs
          },
        )
      Quote(id, children) =>
        Quote(id, set_kind(children, ids, kind, preserve_code_metadata~))
      Table(id, data) =>
        Table(
          id,
          data.map_cells(id, children => {
            set_kind(children, ids, kind, preserve_code_metadata~)
          }),
        )
    }
  })
}

///|
fn same_mark(a : Mark, b : Mark) -> Bool {
  match (a, b) {
    (Link(_), Link(_))
    | (Math(_), Math(_))
    | (Foreground(_), Foreground(_))
    | (Background(_), Background(_)) => true
    _ => a == b
  }
}

///|
fn update_marks(marks : Array[Mark], mark : Mark, remove : Bool) -> Array[Mark] {
  let result = marks.filter(existing => !same_mark(existing, mark))
  if !remove {
    result.push(mark)
  }
  normalize_marks(result)
}

///|
fn format(
  state : State,
  mark : Mark,
  force_remove : Bool,
  enable~ : Bool = false,
) -> State {
  let (start, end) = selected_bounds(state.current)
  if !state.current.supports_inline_formatting() {
    return state
  }
  if mark is Mention(_) ||
    (mark is Link(url) && !safe_link(url) && !force_remove) {
    return state
  }
  if start == end {
    let remove = force_remove || (!enable && state.current.marks.contains(mark))
    let marks = update_marks(state.current.marks, mark, remove)
    let codes = if state.empty_inline_code_side is Some(Inside | Selected) {
      state.empty_inline_codes.map(code => {
        if code.point == state.current.selection.focus {
          { ..code, marks, }
        } else {
          code
        }
      })
    } else {
      state.empty_inline_codes
    }
    return {
      ..state,
      empty_inline_codes: codes,
      current: { ..state.current, marks, },
    }
  }
  let mut all = true
  for leaf in state.current.document.leaves() {
    for
      run in slice_runs(
        leaf.runs,
        (start - leaf.start).max(0),
        (end - leaf.start).max(0),
      ) {
      if !run.marks.contains(mark) {
        all = false
      }
    }
  }
  let remove = force_remove || (!enable && all)
  let mut offset = 0
  fn walk(blocks : Array[Block]) -> Array[Block] {
    blocks.map(block => {
      match block {
        Quote(id, children) => Quote(id, walk(children))
        Table(id, data) => Table(id, data.map_cells(id, walk))
        Text(id, kind, runs) => {
          let length = if kind.is_atomic() {
            1
          } else {
            runs.map(run => run.text).join("").length()
          }
          let left = (start - offset).max(0).min(length)
          let right = (end - offset).max(0).min(length)
          offset = offset + length + 1
          if right <= left {
            block
          } else {
            let result = slice_runs(runs, 0, left)
            result.append(
              slice_runs(runs, left, right).map(run => {
                ..run,
                marks: update_marks(run.marks, mark, remove),
              }),
            )
            result.append(slice_runs(runs, right, length))
            Text(id, kind, normalize_runs(result))
          }
        }
      }
    })
  }
  let document = { blocks: walk(state.current.document.blocks), }
  record(
    state,
    {
      ..state.current,
      document,
      marks: update_marks(state.current.marks, mark, remove),
    },
    state.next_id,
    [
      FormatRange(
        state.current.document.point_at(start),
        state.current.document.point_at(end),
        mark,
        !remove,
      ),
    ],
  )
}

///|
fn toggle_quote(state : State) -> State {
  let ids = selected_ids(state.current)
  let doc = state.current.document
  let mut common : String? = None
  fn find(blocks : Array[Block]) {
    for block in blocks {
      if block is Quote(id, children) {
        let leaves = Document::{ blocks: children, }.leaves()
        if ids.iter().all(selected => leaves.any(leaf => leaf.id == selected)) {
          common = Some(id)
          find(children)
        }
      }
    }
  }
  find(doc.blocks)
  let mut next_id = state.next_id
  fn walk(blocks : Array[Block]) -> Array[Block] {
    let result : Array[Block] = []
    let group : Array[Block] = []
    fn flush() {
      if group.is_empty() {
        return
      }
      let (id, next) = fresh_id(doc, next_id, state.prefix)
      next_id = next
      result.push(Quote(id, group.copy()))
      group.clear()
    }
    for block in blocks {
      match block {
        Text(id, _, _) if common is None && ids.contains(id) =>
          group.push(block)
        Quote(id, children) => {
          flush()
          if common == Some(id) {
            result.append(children)
          } else {
            result.push(
              Quote(
                id,
                if common is Some(_) {
                  walk(children)
                } else {
                  children
                },
              ),
            )
          }
        }
        _ => {
          flush()
          result.push(block)
        }
      }
    }
    flush()
    result
  }
  let document = { blocks: walk(doc.blocks), }
  if document.validate() is Some(_) {
    return state
  }
  record(
    state,
    { ..state.current, document, },
    next_id,
    path_operations(doc, document),
  )
}

///|
fn replace_inline_math(
  state : State,
  start : Int32,
  end : Int32,
  source : String,
) -> State {
  if source.is_empty() || source.contains_any(chars="\n\r\u2028\u2029") {
    return state
  }
  let selection_start = start.min(end)
  let selection_end = start.max(end)
  let document = state.current.document
  let left = document.point_at(selection_start)
  let right = document.point_at(selection_end)
  guard left.block == right.block &&
    document.leaves().iter().find_first(leaf => leaf.id == left.block)
    is Some(leaf) &&
    inline_math_spans(leaf.runs).contains((left.offset, right.offset)) else {
    return state
  }
  let mut offset = 0
  let mut common_marks : Array[Mark]? = None
  for run in leaf.runs {
    let run_end = offset + run.text.length()
    if left.offset < run_end && offset < right.offset {
      let marks = run.marks.filter(mark => !(mark is Mention(_)))
      common_marks = match common_marks {
        Some(previous) => Some(previous.filter(mark => marks.contains(mark)))
        None => Some(marks)
      }
    }
    offset = run_end
  }
  guard common_marks is Some(marks) && marks.any(mark => mark is Math(_)) else {
    return state
  }
  let next = replace_text(
    state,
    selection_start,
    selection_end,
    source,
    insert_marks=marks,
  )
  {
    ..next,
    current: {
      ..next.current,
      marks: marks_at(
        next.current.document,
        next.current.selection.focus,
        after=true,
      ),
    },
  }
}

///|
fn exit_empty_quote(state : State) -> State? {
  let point = state.current.selection.focus
  let leaf = state.current.document
    .leaves()
    .filter(leaf => leaf.id == point.block)[0]
  if !leaf.text.is_empty() {
    return None
  }
  let mut changed = false
  fn walk(blocks : Array[Block]) -> Array[Block] {
    let result : Array[Block] = []
    for block in blocks {
      match block {
        Quote(id, children) if list_content_owner(id) is None =>
          if children.last() is Some(Text(last, _, _)) && last == point.block {
            let rest = children.copy()
            rest.pop() |> ignore
            if !rest.is_empty() {
              result.push(Quote(id, rest))
            }
            result.push(Text(point.block, Paragraph, []))
            changed = true
          } else {
            result.push(Quote(id, walk(children)))
          }
        Quote(id, children) => result.push(Quote(id, walk(children)))
        _ => result.push(block)
      }
    }
    result
  }
  let document = { blocks: walk(state.current.document.blocks), }
  if changed {
    let operations = path_operations(state.current.document, document)
    if leaf.kind != Paragraph {
      operations.push(SetBlockKind(leaf.id, Paragraph))
    }
    Some(
      record(state, { ..state.current, document, }, state.next_id, operations),
    )
  } else {
    None
  }
}

///|
fn State::apply_literal(self : State, command : Command) -> State {
  let selected_empty_code = self.selected_empty_code
  let self = { ..self, operations: [], selected_empty_code: None, }
  match command {
    Select(anchor, focus) => {
      let next = {
        ..self,
        current: select(self.current, anchor, focus, whole_code=true),
        empty_inline_code_side: None,
      }
      next.reconcile_empty_inline_codes()
    }
    SelectEmptyInlineCode(offset, side) => {
      let next = { ..self, current: select(self.current, offset, offset), }
      next.select_empty_inline_code(side)
    }
    SelectInlineCodeBoundary(offset, inside) => {
      let self = { ..self, empty_inline_code_side: None, }
      let current = select(self.current, offset, offset)
      if inline_code_boundary_marks(current.document, current.selection.focus)
        is Some((before, after)) {
        let marks = if before.contains(Code) == inside { before } else { after }
        { ..self, current: { ..current, marks, }, }
      } else {
        { ..self, current, }
      }
    }
    SelectEmptyCode => {
      let { anchor, focus, } = self.current.selection
      if anchor == focus &&
        self.current.document.block(focus.block) is Some(Text(_, kind, runs)) &&
        kind.is_code() &&
        runs.all(run => run.text.is_empty()) {
        { ..self, selected_empty_code: Some(focus.block), }
      } else {
        self
      }
    }
    InsertTable(_, _)
    | TableAction(_, _)
    | ClearTableCells(_, _, _)
    | FillTableCells(_, _, _, _, _)
    | PasteTableCells(_, _, _, _)
    | FormatTableCells(_, _, _, _, _)
    | SubmitTableCell
    | NavigateTable(_) if self.composing || self.read_only => self
    InsertTable(reference, after) => insert_table(self, reference, after)
    TableAction(id, edit) => table_action(self, id, edit)
    ClearTableCells(id, rows, columns) =>
      clear_table_cells(self, id, rows, columns)
    FillTableCells(id, source_row, source_column, rows, columns) =>
      fill_table_cells(self, id, source_row, source_column, rows, columns)
    PasteTableCells(id, rows, columns, fragment) =>
      paste_table_cells(self, id, rows, columns, fragment)
    FormatTableCells(id, rows, columns, mark, enabled) =>
      format_table_cells(self, id, rows, columns, mark, enabled)
    NavigateTable(backwards) => navigate_table(self, backwards)
    SubmitTableCell => submit_table_cell(self)
    SetReadOnly(value) => { ..self, read_only: value, composing: false, }
    _ if self.read_only => self
    RenameCodeBlock(id, filename) => rename_code_block(self, id, filename)
    ToggleCodeHeightLimit(id)
    | ResizeCodeBlock(id, _)
    | ToggleCodeWordWrap(id)
    | ToggleCodeLineNumbers(id)
    | ToggleCodeBracketMatching(id) => update_code_settings(self, id, command)
    SetTodoChecked(id, checked) => {
      if self.composing {
        return self
      }
      let document = self.current.document
      guard document.block(id) is Some(Text(_, kind, _)) &&
        kind.is_todo() &&
        kind.todo_checked() != checked else {
        return self
      }
      record(
        self,
        {
          ..self.current,
          document: {
            blocks: set_kind(
              document.blocks,
              Set::from_array([id]),
              todo_kind(checked, kind.list_depth(), kind.todo_due()),
            ),
          },
        },
        self.next_id,
        [SetTodoChecked(id, checked)],
      )
    }
    SetTodoDue(id, due) => {
      if self.composing || (due is Some(value) && !value.valid()) {
        return self
      }
      let document = self.current.document
      guard document.block(id) is Some(Text(_, kind, _)) &&
        kind.is_todo() &&
        kind.todo_due() != due else {
        return self
      }
      record(
        self,
        {
          ..self.current,
          document: {
            blocks: set_kind(
              document.blocks,
              Set::from_array([id]),
              todo_kind(kind.todo_checked(), kind.list_depth(), due),
            ),
          },
        },
        self.next_id,
        [SetTodoDue(id, due)],
      )
    }
    BeginComposition => { ..self.end_input_sequence(), composing: true, }
    EndComposition => { ..self, composing: false, }
    Undo | Redo => self // History belongs to the collaboration adapter.
    Replace(start, end, text) | InputText(start, end, text) =>
      replace_text(self, start, end, text, preserve_empty_code=true)
    InsertInlineMath(start, end, source) =>
      insert_inline_math(self, start, end, source)
    ReplaceInlineMath(start, end, source) =>
      replace_inline_math(self, start, end, source)
    MoveText(start, end, target) => move_text(self, start, end, target)
    InsertMention(start, end, mention) =>
      insert_mention(self, start, end, mention)
    InsertInline(start, end, text, mark) =>
      insert_inline(self, start, end, text, mark)
    PasteFragment(_) if self.composing => self
    PasteFragment(fragment) => paste_fragment(self, fragment)
    PasteText(_) if self.composing => self
    PasteText(text) => {
      let (start, end) = selected_bounds(self.current)
      replace_text(self, start, end, text)
    }
    PastePlainText(_) if self.composing => self
    PastePlainText(text) => {
      let (start, end) = selected_bounds(self.current)
      replace_text(self, start, end, text, insert_marks=[])
    }
    Insert(text) => {
      let (start, end) = selected_bounds(self.current)
      let active = self.current.document
        .leaves()
        .iter()
        .find_first(leaf => leaf.id == self.current.selection.focus.block)
        .unwrap()
      if text == "\n" &&
        active.kind.is_atomic() &&
        self.current.selection.anchor.block == active.id {
        return exit_atomic(self)
      }
      if text == "\n" && start == end {
        let leaf = active
        if leaf.kind.is_code() {
          let offset = self.current.selection.focus.offset
          let prefix = leaf.text[:offset]
            .to_owned()
            .split("\n")
            .to_array()
            .last()
            .unwrap()
            .to_owned()
          let mut indent = 0
          while indent < prefix.length() &&
                (
                  prefix.unsafe_get(indent) == 32 ||
                  prefix.unsafe_get(indent) == 9
                ) {
            indent += 1
          }
          return replace_text(
            self,
            start,
            end,
            "\n" + prefix[:indent].to_owned(),
          )
        }
        if !leaf.kind.is_list() && exit_empty_quote(self) is Some(next) {
          return next
        }
        if leaf.text.is_empty() && leaf.kind is Heading(_) {
          return self.apply(SetKind(Paragraph))
        }
      }
      replace_text(self, start, end, text, split_heading=text == "\n")
    }
    ModifiedEnter => modified_enter(self)
    Backspace | DeleteForward | DeleteWithMermaidPreview(_, _) => {
      let (deletion, preview) = match command {
        DeleteWithMermaidPreview(id, backwards) if self.current.document.block(
            id,
          )
          is Some(Text(_, kind, _)) &&
          kind.code_language() == Some("mermaid") =>
          (if backwards { Backspace } else { DeleteForward }, Some(id))
        DeleteWithMermaidPreview(_, _) => return self
        _ => (command, None)
      }
      match (self.empty_inline_code_side, deletion) {
        (Some(Inside), _) => return self.select_empty_inline_code(Selected)
        (Some(Selected), _) => return self.remove_empty_inline_code()
        (Some(After), Backspace) | (Some(Before), DeleteForward) =>
          return self.select_empty_inline_code(Inside)
        _ => ()
      }
      if selected_empty_code is Some(block) && !self.composing {
        return delete_block(self, block)
      }
      let (start, end) = selected_bounds(self.current)
      if start != end {
        let { document, .. } = self.current
        let left = document.point_at(start)
        let right = document.point_at(end)
        if preview == Some(left.block) &&
          left.block == right.block &&
          left.offset == 0 &&
          document
          .leaves()
          .iter()
          .any(leaf => {
            leaf.id == right.block && right.offset == leaf.text.length()
          }) {
          return delete_block(self, left.block)
        }
        return replace_text(self, start, end, "", preserve_empty_code=true)
      }
      if deletion == Backspace &&
        inline_code_boundary_marks(
          self.current.document,
          self.current.selection.focus,
        )
        is Some((before, after)) &&
        self.current.marks.contains(Code) == after.contains(Code) {
        return { ..self, current: { ..self.current, marks: before, }, }
      }
      if deletion == Backspace &&
        backspace_boundary(self, preview?) is Some(next) {
        return next
      }
      if deletion == DeleteForward &&
        forward_delete_boundary(self, preview?) is Some(next) {
        return next
      }
      let text = self.current.document.plain_text()
      let leaves = self.current.document.leaves()
      let index = leaves
        .filter(leaf => {
          leaf.id != self.current.selection.focus.block && leaf.start < start
        })
        .length()
      let leaf = leaves[index]
      if deletion == DeleteForward &&
        self.current.selection.focus.offset == leaf.text.length() &&
        index + 1 < leaves.length() &&
        (
          leaves[index + 1].kind.is_atomic() ||
          preview == Some(leaves[index + 1].id)
        ) {
        return delete_block(self, leaves[index + 1].id)
      }
      if deletion == Backspace {
        if start == 0 {
          return self
        }
        let previous = boundary(text, start - 1)
        replace_text(self, previous, start, "", preserve_empty_code=true)
      } else {
        if end == text.length() {
          return self
        }
        let next = if boundary(text, end + 1) == end {
          end + 2
        } else {
          end + 1
        }
        replace_text(self, end, next, "", preserve_empty_code=true)
      }
    }
    SetKind(kind) => {
      if kind == Divider {
        return insert_divider(self)
      }
      if kind is Image(attrs) {
        return insert_image(self, attrs)
      }
      if kind is Attachment(attrs) {
        return if attrs.valid() { insert_atomic(self, kind) } else { self }
      }
      if kind is MathBlock(source) {
        return insert_math_block(self, source)
      }
      if (kind.code_language() is Some(language) && !is_code_language(language)) ||
        !valid_code_filename(kind.code_filename()) ||
        !kind.code_height().valid() {
        return self
      }
      if kind is Heading(level) && (level < 1 || level > 4) {
        return self
      }
      if (kind is NestedList(_, depth) && (depth < 1 || depth > max_list_depth)) ||
        (
          kind.is_todo() &&
          (kind.list_depth() < 0 || kind.list_depth() > max_list_depth)
        ) ||
        (kind.todo_due() is Some(due) && !due.valid()) {
        return self
      }
      let document = {
        blocks: set_kind(
          self.current.document.blocks,
          selected_ids(self.current),
          kind,
        ),
      }
      record(
        self,
        {
          ..self.current,
          selection: {
            anchor: document.point_at(
              document.offset_of(self.current.selection.anchor),
            ),
            focus: document.point_at(
              document.offset_of(self.current.selection.focus),
            ),
          },
          document,
        },
        self.next_id,
        document
        .leaves()
        .fold(init=[], (operations, leaf) => {
          let old = self.current.document
            .leaves()
            .iter()
            .find_first(old => old.id == leaf.id)
            .unwrap()
          if old.kind.list_base() != leaf.kind.list_base() {
            operations.push(SetBlockKind(leaf.id, leaf.kind.list_base()))
            if old.kind.is_code() && leaf.kind.is_code() {
              let filename = leaf.kind.code_filename()
              let height = leaf.kind.code_height()
              let previous = old.kind.code_height()
              if filename != old.kind.code_filename() {
                operations.push(SetCodeFilename(leaf.id, filename))
              }
              if height.limited != previous.limited {
                operations.push(SetCodeHeightLimit(leaf.id, height.limited))
              }
              if height.pixels != previous.pixels {
                operations.push(SetCodeHeight(leaf.id, height.pixels))
              }
              let display = leaf.kind.code_display()
              let previous = old.kind.code_display()
              if display.word_wrap != previous.word_wrap {
                operations.push(SetCodeWordWrap(leaf.id, display.word_wrap))
              }
              if display.line_numbers != previous.line_numbers {
                operations.push(
                  SetCodeLineNumbers(leaf.id, display.line_numbers),
                )
              }
              if display.bracket_matching != previous.bracket_matching {
                operations.push(
                  SetCodeBracketMatching(leaf.id, display.bracket_matching),
                )
              }
            }
          }
          if leaf.kind.is_list() &&
            (
              !old.kind.is_list() ||
              old.kind.list_depth() != leaf.kind.list_depth()
            ) {
            operations.push(SetListDepth(leaf.id, leaf.kind.list_depth()))
          }
          operations
        }),
      )
    }
    ToggleMark(Code) if self.empty_inline_code_side is Some(Inside | Selected) =>
      self.remove_empty_inline_code()
    ToggleMark(mark) => format(self, mark, false)
    SetForeground(color) =>
      format(
        self,
        Foreground(color.unwrap_or(Gray)),
        color is None,
        enable=true,
      )
    SetBackground(color) =>
      format(
        self,
        Background(color.unwrap_or(LightGray)),
        color is None,
        enable=true,
      )
    InsertBlock(insertion) => insert_block(self, insertion)
    InsertDivider => insert_divider(self)
    InsertMathBlock(source) => insert_math_block(self, source)
    SetMathBlock(id, source) => update_math_block(self, id, source)
    InsertImage(attrs) => insert_image(self, attrs)
    SetImageAlignment(id, _) | ToggleImageHiDpi(id) =>
      update_image_settings(self, id, command)
    EnsureTrailingParagraph => ensure_trailing_paragraph(self)
    IndentList if self.composing => self
    OutdentList if self.composing => self
    IndentList => indent_list(self, false)
    OutdentList => indent_list(self, true)
    IndentCode(outdent) => indent_code(self, outdent)
    ExitCode => exit_code(self)
    RemoveLink => format(self, Link(""), true)
    ToggleQuote => toggle_quote(self)
    UnwrapContainer(id) => unwrap_container(self, id)
    DeleteBlock(id) => delete_block(self, id)
    DuplicateBlock(id) => duplicate_block(self, id)
    MoveBlock(_, _, _) if self.composing => self
    MoveBlock(id, target, after) => move_block(self, id, target, after)
    MoveBlockTo(_, _) | MoveHeadingSectionTo(_, _) if self.composing => self
    MoveBlockTo(id, destination) => move_block_to(self, id, destination)
    MoveHeadingSectionTo(id, destination) =>
      move_block_to(self, id, destination, section=true)
  }
}

///|
fn path_operations(before : Document, after : Document) -> Array[Operation] {
  let old = before.quote_paths()
  let result : Array[Operation] = []
  for id, path in after.quote_paths() {
    if old.get(id) != Some(path) {
      result.push(SetQuotePath(id, path))
    }
  }
  result
}
