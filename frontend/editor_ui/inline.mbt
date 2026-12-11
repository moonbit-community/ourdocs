///|
#derive(Eq)
priv enum InlineForm {
  Link
  Code
  Math
  InsertMath
  Emoji
  Date
  Time
}

///|
/// Confirm only if the captured text still occupies the original leaf.
#derive(Eq)
pub struct InlineTarget {
  block : String
  anchor : Bytes
  focus : Bytes
  text : String
}

///|
fn capture_inline_target(
  editor : @browser.Editor,
  snapshot : @core.Snapshot,
  start : Int32,
  end : Int32,
) -> InlineTarget? {
  let left = snapshot.document.point_at(start)
  let right = snapshot.document.point_at(end)
  guard left.block == right.block &&
    snapshot.document.leaves().iter().find_first(leaf => leaf.id == left.block)
    is Some(leaf) &&
    leaf.kind.supports_inline_formatting() else {
    return None
  }
  let text = leaf.text[left.offset:right.offset].to_owned()
  guard !text.contains_any(chars="\n\r\u2028\u2029") else { return None }
  guard !@core.mention_spans(leaf.runs).any(span => {
    left.offset < span.1 && span.0 < right.offset
  }) else {
    return None
  }
  let (anchor, focus) = (editor.capture)(start, end)
  Some({ block: leaf.id, anchor, focus, text, })
}

///|
pub fn InlineTarget::resolve(
  self : InlineTarget,
  editor : @browser.Editor,
) -> (Int32, Int32)? {
  guard (editor.resolve)(self.anchor, self.focus) is Some((start, end)) &&
    start <= end else {
    return None
  }
  let doc = (editor.read)().document
  let left = doc.point_at(start)
  let right = doc.point_at(end)
  guard left.block == self.block &&
    right.block == self.block &&
    doc.leaves().iter().find_first(leaf => leaf.id == self.block) is Some(leaf) &&
    leaf.kind.supports_inline_formatting() &&
    leaf.text[left.offset:right.offset] == self.text[:] &&
    !@core.mention_spans(leaf.runs).any(span => {
      left.offset < span.1 && span.0 < right.offset
    }) else {
    return None
  }
  Some((start, end))
}

///|
fn inline_choices(
  language : String,
  query : String,
  mentions : Bool,
  todo~ : Bool = false,
) -> Array[Choice] {
  let options = [
    ("inline-link", "editor.insertLink", "link", "link url hyperlink 链接"),
    (
      "inline-code", "editor.code", "code-block", "inline code snippet 行内代码 代码",
    ),
    (
      "inline-math", "editor.insertMath", "math", "math formula equation latex tex 公式 行内公式",
    ),
    (
      "inline-mention", "editor.insertMention", "mention", "mention person people @ 提及 人员",
    ),
    (
      "inline-emoji", "editor.insertEmoji", "emoji", "emoji emoticon 表情 表情符号",
    ),
    (
      "inline-date", "editor.insertDate", "calendar", "date calendar 日期 日历",
    ),
    ("inline-time", "editor.insertTime", "clock", "time clock 时间 时刻"),
    (
      "inline-due", "editor.setTodoDue", "calendar", "due deadline 截止 到期",
    ),
  ]
  let query = query.to_lower()
  options
  .iter()
  .filter_map(option => {
    let (id, key, icon, search) = option
    if (id == "inline-mention" && !mentions) || (id == "inline-due" && !todo) {
      return None
    }
    let label = @i18n.text(language, key)
    if label.to_lower().has_prefix(query) ||
      search.split(" ").any(word => word.has_prefix(query)) {
      Some(Choice::{ id, label, detail: "", icon, })
    } else {
      None
    }
  })
  .to_array()
}

///|
fn focus_inline_form(id : String) -> @rabbita.Cmd {
  @cmd.custom_cmd(
    _ => {
      place_surface(id)
      focus_inline_input(id)
    },
    kind=@cmd.after_render,
  )
}
