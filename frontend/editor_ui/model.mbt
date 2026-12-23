///|
#derive(Eq)
priv enum Surface {
  Closed
  MathBlockEditor(MathBlockTarget)
  Selection
  Slash(String, String, Int32, Int32)
  EmojiInput(String, String, Int32, Int32)
  BlockMenu(String)
  SelectionMenu(String)
  LinkPreview(String, Int32, String)
  LinkEditor(Bytes, Bytes, InlineTarget?)
  InlineEditor(InlineTarget, InlineForm)
  TodoDueEditor(String, InlineTarget?)
  ColorEditor(Bytes, Bytes)
  PasteOptions(@browser.PasteOptions)
}

///|
#derive(Eq)
priv enum MathBlockTarget {
  Existing(String)
  AtSlash(InlineTarget)
  Before(String)
  After(String)
}

///|
#derive(Eq)
priv struct Chrome {
  surface : Surface
  hovered : String
  clipboard_busy : Bool
  clipboard_error : Bool
  focused : Bool
  keyboard_open : Bool
  rail : String
  rail_retiring : Int32
  menu : @menu.State
  menu_pointer : Bool
  address : String
  inline_text : String
  emoji_category : Int32
  date_value : String
  time_value : String
  due_zone : String
  invalid : Bool
  dismissed : String
  last_color : ColorChoice
}

///|
#derive(Eq)
priv enum ColorChoice {
  Text(@core.TextColor)
  Highlight(@core.BackgroundColor)
}

///|
let default_highlight_color : @core.BackgroundColor = LightYellow

///|
fn ColorChoice::is_background(self : ColorChoice) -> Bool {
  self is Highlight(_)
}

///|
fn ColorChoice::css_value(self : ColorChoice) -> String {
  match self {
    Text(color) => color.css_value()
    Highlight(color) => color.css_value()
  }
}

///|
fn ColorChoice::command(
  self : ColorChoice,
  snapshot : @core.Snapshot,
) -> @core.Command {
  let active = mark_color(snapshot.selection_marks(), self.is_background())
    is Some(_)
  match self {
    Highlight(color) => SetBackground(if active { None } else { Some(color) })
    Text(color) => SetForeground(if active { None } else { Some(color) })
  }
}

///|
priv enum ChromeMsg {
  Tick
  MouseSelectionStarted
  MouseSelectionFinished
  Input(@browser.InputEvent)
  Menu(@menu.Event)
  Clipboard(String)
  ClipboardDone(String, Bool)
  PasteChoice(String)
  Event(String)
  Action(String)
  Address(String)
  InlineText(String)
  EmojiCategory(Int32)
  DateValue(String)
  TimeValue(String)
  Close
}

///|
priv struct Choice {
  id : String
  label : String
  detail : String
  icon : String
}

///|
fn block_choices(
  language : String,
  query~ : String = "",
  images~ : Bool = false,
  document_heading~ : Bool = false,
) -> Array[Choice] {
  let items = [
    (
      "paragraph", "editor.paragraph", "editor.paragraphHint", "paragraph", "text paragraph 正文 段落 文本",
    ),
    (
      "heading1", "editor.heading1", "editor.heading1Hint", "heading1", "h1 heading title 一级 标题",
    ),
    (
      "heading2", "editor.heading2", "editor.heading2Hint", "heading2", "h2 heading 二级 标题",
    ),
    (
      "heading3", "editor.heading3", "editor.heading3Hint", "heading3", "h3 heading 三级 标题",
    ),
    (
      "heading4", "editor.heading4", "editor.heading4Hint", "heading4", "h4 heading 四级 标题",
    ),
    ("table", "editor.table", "editor.tableHint", "table", "table grid 表格"),
    (
      "todo-list", "editor.todoList", "editor.todoListHint", "todo-list", "todo task checklist check list 待办 任务 清单",
    ),
    ("quote", "editor.quote", "editor.quoteHint", "quote", "quote 引用"),
    (
      "bulleted-list", "editor.bulletedList", "editor.bulletedListHint", "bulleted-list",
      "bullet bulleted unordered list 无序 列表",
    ),
    (
      "numbered-list", "editor.numberedList", "editor.numberedListHint", "numbered-list",
      "number numbered ordered list 有序 编号 列表",
    ),
    (
      "code-block", "editor.codeBlock", "editor.codeBlockHint", "code-block", "code snippet source 代码 代码块",
    ),
    (
      "mermaid", "editor.mermaidBlock", "editor.mermaidBlockHint", "mermaid", "mermaid diagram flowchart sequence 图表 流程图 时序图",
    ),
    (
      "image", "editor.image", "editor.imageHint", "image", "image picture photo 图片 图像",
    ),
    (
      "divider", "editor.divider", "editor.dividerHint", "divider", "divider separator horizontal rule 分割线 分隔线",
    ),
    (
      "math-block", "editor.mathBlock", "editor.mathBlockHint", "math", "math formula equation latex tex display block 公式 公式块",
    ),
  ]
  let query = query.to_lower()
  items
  .iter()
  .filter_map(item => {
    let (id, key, hint, icon, search) = item
    if (id == "image" && !images) ||
      (id == "heading1" && query.is_empty() && !document_heading) {
      return None
    }
    let label = @i18n.text(language, key)
    if query.is_empty() ||
      label.to_lower().has_prefix(query) ||
      search.split(" ").any(word => word.has_prefix(query)) {
      Some(Choice::{ id, label, detail: @i18n.text(language, hint), icon, })
    } else {
      None
    }
  })
  .to_array()
}

///|
fn active_leaf(snapshot : @core.Snapshot) -> @core.Leaf {
  snapshot.document
  .leaves()
  .filter(leaf => leaf.id == snapshot.selection.focus.block)[0]
}

///|
fn slash_state(snapshot : @core.Snapshot, marker~ : String = "/") -> Surface {
  if snapshot.selection.anchor != snapshot.selection.focus {
    return Closed
  }
  let leaf = active_leaf(snapshot)
  if leaf.kind.is_code() || leaf.kind.is_atomic() {
    return Closed
  }
  let prefix = leaf.text[:snapshot.selection.focus.offset]
  guard prefix.rev_find(marker) is Some(offset) &&
    (offset == 0 || " \t\u2028\u3000".contains(prefix[offset - 1:offset])) else {
    return Closed
  }
  let query = prefix[offset + 1:]
  guard query.length() < 40 &&
    !query.contains_any(chars=" \t\r\n\u2028\u3000\\") &&
    (marker == "/" || !query.contains_any(chars="/.,;!?，。；！？")) else {
    return Closed
  }
  let mut at = 0
  for run in leaf.runs {
    at += run.text.length()
    if offset < at {
      if run.marks.any(mark => mark is (Code | Mention(_) | Math(_))) {
        return Closed
      }
      break
    }
  }
  let start = leaf.start + offset
  let end = leaf.start + prefix.length()
  if marker == ":" {
    EmojiInput(leaf.id, query.to_owned(), start, end)
  } else {
    Slash(leaf.id, query.to_owned(), start, end)
  }
}

///|
fn selection_key(snapshot : @core.Snapshot) -> String {
  "\{snapshot.selection.anchor.block}:\{snapshot.selection.anchor.offset}:\{snapshot.selection.focus.block}:\{snapshot.selection.focus.offset}:\{snapshot.document.plain_text().length()}"
}

///|
fn type_commands(
  snapshot : @core.Snapshot,
  block : String,
  choice : String,
) -> Array[@core.Command] {
  if choice == "math-block" {
    return []
  }
  guard snapshot.document.leaves().iter().find_first(leaf => leaf.id == block)
    is Some(leaf) else {
    return []
  }
  let commands : Array[@core.Command] = [Select(leaf.start, leaf.start)]
  if choice == "divider" {
    commands.push(InsertDivider)
    return commands
  }
  let quoted = !snapshot.document.quote_paths()[block].is_empty()
  if choice == "quote" {
    if !quoted {
      commands.push(ToggleQuote)
    }
  } else {
    commands.push(
      SetKind(
        match choice {
          "heading1" => Heading(1)
          "heading2" => Heading(2)
          "heading3" => Heading(3)
          "heading4" => Heading(4)
          "bulleted-list" => BulletedList
          "numbered-list" => NumberedList
          "todo-list" => Todo(false, 0)
          "code-block" => CodeBlock("moonbit")
          "mermaid" => CodeBlock("mermaid")
          _ => Paragraph
        },
      ),
    )
  }
  commands
}

///|
fn menu_items(
  chrome : Chrome,
  language : String,
  snapshot : @core.Snapshot,
  folded~ : Set[String] = Set([]),
) -> Array[Choice] {
  match chrome.surface {
    BlockMenu(block) | SelectionMenu(block) =>
      node_choices(snapshot, block, language, folded=folded.contains(block))
    _ => []
  }
}

///|
fn node_choices(
  snapshot : @core.Snapshot,
  block : String,
  language : String,
  folded~ : Bool = false,
) -> Array[Choice] {
  node_action_ids(snapshot, block, folded~).map(id => {
    let (label, detail, icon) = match id {
      "edit-math-block" => ("editor.editMathBlock", "", "math")
      "table-header-row" => ("editor.tableHeaderRow", "", "table-header-row")
      "table-header-column" =>
        ("editor.tableHeaderColumn", "", "table-header-column")
      "table-alignment" => ("editor.tableAlignment", "", "align-left")
      "image-alignment" => ("editor.imageAlignment", "", "align-left")
      "image-hidpi" => ("editor.imageHiDpi", "", "fixed-width")
      "table-reset-row-heights" =>
        ("editor.tableResetAllRowHeights", "", "align-middle")
      "todo-due" => ("editor.setTodoDue", "", "calendar")
      "unwrap" => ("editor.unwrapContainer", "", "paragraph")
      "collapse-section" => ("editor.collapseSection", "", "right")
      "expand-section" => ("editor.expandSection", "", "down")
      "turn" => ("editor.turnInto", "", "paragraph")
      "open-list-content" =>
        ("editor.openListContent", "⌘/Ctrl+Enter", "quote")
      "indent-list" => ("editor.indentList", "Tab", "right")
      "outdent-list" => ("editor.outdentList", "Shift+Tab", "left")
      "move-up" => ("editor.moveUp", "Alt+Shift+↑", "up")
      "move-down" => ("editor.moveDown", "Alt+Shift+↓", "down")
      "insert-before" => ("editor.insertAbove", "", "plus")
      "insert" => ("editor.insertBelow", "", "plus")
      "duplicate" => ("editor.duplicateBlock", "", "copy")
      _ => ("editor.deleteBlock", "", "delete")
    }
    { id, label: @i18n.text(language, label), detail, icon, }
  })
}

///|
fn link_spans(leaf : @core.Leaf) -> Array[(Int32, Int32, String)] {
  let spans : Array[(Int32, Int32, String)] = []
  let mut at = leaf.start
  for run in leaf.runs {
    let next = at + run.text.length()
    let link = run.marks
      .iter()
      .filter_map(mark => {
        match mark {
          Link(url) => Some(url)
          _ => None
        }
      })
      .next()
    if link is Some(url) {
      if spans.last() is Some((left, right, previous)) &&
        right == at &&
        previous == url {
        spans.pop() |> ignore
        spans.push((left, next, url))
      } else {
        spans.push((at, next, url))
      }
    }
    at = next
  }
  spans
}

///|
fn selected_links(snapshot : @core.Snapshot) -> Array[(Int32, Int32, String)] {
  let anchor = snapshot.document.offset_of(snapshot.selection.anchor)
  let focus = snapshot.document.offset_of(snapshot.selection.focus)
  if anchor == focus {
    let spans = link_spans(active_leaf(snapshot))
    return match
      spans.iter().find_first(span => anchor >= span.0 && anchor < span.1) {
      Some(span) => [span]
      None => spans.filter(span => span.1 == anchor)
    }
  }
  let start = anchor.min(focus)
  let end = anchor.max(focus)
  let result = []
  for leaf in snapshot.selected_leaves() {
    result.append(
      link_spans(leaf).filter(span => span.0 < end && span.1 > start),
    )
  }
  result
}

///|
fn hovered_link_range(
  snapshot : @core.Snapshot,
  block : String,
  offset : Int32,
  address : String,
) -> (Int32, Int32)? {
  guard @core.safe_link(address) else { return None }
  guard snapshot.document.leaves().iter().find_first(leaf => leaf.id == block)
    is Some(leaf) else {
    return None
  }
  let at = leaf.start + offset
  link_spans(leaf)
  .iter()
  .find_first(span => span.0 <= at && at < span.1 && span.2 == address)
  .map(span => (span.0, span.1))
}
