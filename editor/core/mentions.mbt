///|
/// Username mentions in plain text use ASCII handles, with a boundary that
/// excludes email addresses and other handles.
pub fn username_mention_spans(text : String) -> Array[(Int32, Int32)] {
  fn handle_char(unit : UInt16) -> Bool {
    (unit >= 97 && unit <= 122) ||
    (unit >= 65 && unit <= 90) ||
    (unit >= 48 && unit <= 57) ||
    unit == 95 ||
    unit == 45
  }
  let spans = []
  let mut i = 0
  while i < text.length() {
    if text.unsafe_get(i) == 64 &&
      (
        i == 0 ||
        ({
          let previous = text.unsafe_get(i - 1)
          !handle_char(previous) &&
          previous != 64 &&
          previous != 43 &&
          previous != 46
        })
      ) {
      let start = i
      i += 1
      while i < text.length() && handle_char(text.unsafe_get(i)) {
        i += 1
      }
      if i - start >= 4 && i - start <= 33 {
        spans.push((start, i))
      }
    } else {
      i += 1
    }
  }
  spans
}

///|
/// Identity belongs to this occurrence, independent of its current location.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Mention {
  id : String
  user_id : String
  name : String
}

///|
pub fn Mention::valid(self : Mention) -> Bool {
  self.id.length() == 32 &&
  self.id.iter().all(c => (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) &&
  !self.user_id.is_empty() &&
  self.user_id.length() <= 128 &&
  !self.name.is_empty() &&
  self.name.length() <= 100 &&
  self.name.iter().all(c => c >= ' ' && c != '\u2028' && c != '\u2029')
}

///|
fn mention_label(mention : Mention) -> String {
  "@" + mention.name
}

///|
fn mention_of(marks : Array[Mark]) -> Mention? {
  for mark in marks {
    if mark is Mention(mention) {
      return Some(mention)
    }
  }
  None
}

///|
pub fn Run::without_mention(self : Run) -> Run {
  { ..self, marks: self.marks.filter(mark => !(mark is Mention(_))), }
}

///|
/// Adjacent formatted runs can describe one mention. An incomplete occurrence
/// in legacy or remotely merged content is shown as ordinary text.
pub fn project_mentions(runs : Array[Run]) -> Array[Run] {
  if !runs.any(run => mention_of(run.marks) is Some(_)) {
    return runs
  }
  let result = []
  let mut index = 0
  while index < runs.length() {
    let run = runs[index]
    if mention_of(run.marks) is Some(mention) {
      let group = [run]
      index += 1
      while index < runs.length() &&
            mention_of(runs[index].marks) == Some(mention) {
        group.push(runs[index])
        index += 1
      }
      let text = group.map(run => run.text).join("")
      result.append(
        if mention.valid() && text == mention_label(mention) {
          group
        } else {
          group.map(run => run.without_mention())
        },
      )
    } else {
      result.push(run)
      index += 1
    }
  }
  result
}

///|
/// Complete inline atoms, expressed in the block's UTF-16 text coordinates.
pub fn mention_spans(runs : Array[Run]) -> Array[(Int32, Int32, Mention)] {
  let spans : Array[(Int32, Int32, Mention)] = []
  let mut start = 0
  for run in project_mentions(runs) {
    let end = start + run.text.length()
    if mention_of(run.marks) is Some(mention) {
      match spans.last() {
        Some((left, right, previous)) if right == start && previous == mention =>
          spans[spans.length() - 1] = (left, end, mention)
        _ => spans.push((start, end, mention))
      }
    }
    start = end
  }
  spans
}

///|
fn snap_selection_point(
  doc : Document,
  point : Point,
  side : Int32,
  whole_code~ : Bool = false,
) -> Point {
  guard doc.block(point.block) is Some(Text(_, kind, runs)) else {
    return point
  }
  if kind.is_code() {
    if whole_code {
      return {
        ..point,
        offset: if side < 0 {
          0
        } else {
          runs.fold(init=0, (length, run) => length + run.text.length())
        },
      }
    }
    return point
  }
  // A caret snaps to its nearest side; range endpoints expand outwards.
  for span in mention_spans(runs) {
    let (start, end, _) = span
    if start < point.offset && point.offset < end {
      return {
        ..point,
        offset: if side < 0 ||
          (side == 0 && point.offset - start < end - point.offset) {
          start
        } else {
          end
        },
      }
    }
  }
  point
}

///|
fn snap_selection(
  doc : Document,
  selection : Selection,
  whole_code~ : Bool = false,
) -> Selection {
  if selection.anchor == selection.focus {
    let caret = snap_selection_point(doc, selection.focus, 0)
    return { anchor: caret, focus: caret, }
  }
  let direction = if doc.offset_of(selection.anchor) <
    doc.offset_of(selection.focus) {
    1
  } else {
    -1
  }
  let whole_code = whole_code && selection.anchor.block != selection.focus.block
  {
    anchor: snap_selection_point(doc, selection.anchor, -direction, whole_code~),
    focus: snap_selection_point(doc, selection.focus, direction, whole_code~),
  }
}

///|
pub fn Document::mentions(self : Document) -> Array[Mention] {
  let result = []
  for leaf in self.leaves() {
    if leaf.kind.is_code() {
      continue
    }
    for span in mention_spans(leaf.runs) {
      result.push(span.2)
    }
  }
  result
}

///|
fn insert_mention(
  state : State,
  start : Int32,
  end : Int32,
  mention : Mention,
) -> State {
  if state.composing || !mention.valid() || start >= end {
    return state
  }
  let doc = state.current.document
  let left = doc.point_at(start)
  let right = doc.point_at(end)
  guard left.block == right.block &&
    doc.block(left.block) is Some(Text(_, kind, runs)) &&
    !kind.is_atomic() &&
    !kind.is_code() &&
    slice_runs(runs, left.offset, right.offset)
    .map(run => run.text)
    .join("")
    .has_prefix("@") else {
    return state
  }
  let marks = state.current.marks.filter(mark => {
    !(mark is Link(_) || mark is Mention(_))
  })
  let inserted = replace_text(
    state,
    start,
    end,
    mention_label(mention),
    insert_marks=[..marks, Mention(mention)],
  )
  { ..inserted, current: { ..inserted.current, marks, }, }
}

///|
fn insert_inline(
  state : State,
  start : Int32,
  end : Int32,
  text : String,
  mark : Mark,
) -> State {
  if state.composing ||
    text.is_empty() ||
    text.contains_any(chars="\n\r\u2028\u2029") {
    return state
  }
  match mark {
    Code => ()
    Link(url) if safe_link(url) => ()
    Mention(mention) if mention.valid() && text == mention_label(mention) => ()
    _ => return state
  }
  let doc = state.current.document
  let left = doc.point_at(start)
  let right = doc.point_at(end)
  guard start <= end &&
    doc.offset_of(left) == start &&
    doc.offset_of(right) == end &&
    left.block == right.block &&
    doc.block(left.block) is Some(Text(_, kind, runs)) &&
    kind.supports_inline_formatting() &&
    !mention_spans(runs).any(span => {
      left.offset < span.1 && span.0 < right.offset
    }) else {
    return state
  }
  let marks = marks_at(doc, left).filter(mark => {
    !(mark is Link(_) || mark is Mention(_) || mark is Code)
  })
  let inserted = replace_text(
    state,
    start,
    end,
    text,
    insert_marks=[..marks, mark],
  )
  { ..inserted, current: { ..inserted.current, marks, }, }
}

///|
fn insert_inline_math(
  state : State,
  start : Int32,
  end : Int32,
  source : String,
) -> State {
  if state.composing ||
    source.is_empty() ||
    source.contains_any(chars="\n\r\u2028\u2029") {
    return state
  }
  let doc = state.current.document
  let left = doc.point_at(start)
  let right = doc.point_at(end)
  guard start <= end &&
    doc.offset_of(left) == start &&
    doc.offset_of(right) == end &&
    left.block == right.block &&
    doc.block(left.block) is Some(Text(_, kind, runs)) &&
    kind.supports_inline_formatting() &&
    !mention_spans(runs).any(span => {
      left.offset < span.1 && span.0 < right.offset
    }) else {
    return state
  }
  let math_ids : Array[String] = []
  for leaf in doc.leaves() {
    for run in leaf.runs {
      for mark in run.marks {
        if mark is Math(id) {
          math_ids.push(id)
        }
      }
    }
  }
  let mut next_id = state.next_id
  let mut math_id = "\{state.prefix}:math:\{next_id}"
  while math_ids.contains(math_id) {
    next_id = next_id + 1
    math_id = "\{state.prefix}:math:\{next_id}"
  }
  next_id = next_id + 1
  let marks = marks_at(doc, left).filter(mark => {
    !(mark is (Link(_) | Mention(_) | Code | Math(_)))
  })
  let inserted = replace_text(
    state,
    start,
    end,
    source,
    insert_marks=[..marks, Math(math_id)],
  )
  { ..inserted, current: { ..inserted.current, marks, }, next_id, }
}
