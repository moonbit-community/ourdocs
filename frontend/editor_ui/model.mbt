///|
#derive(Eq)
priv enum Surface {
  Closed
  Selection
  Slash(String, String, Int32, Int32)
  BlockMenu(String)
  LinkEditor(Bytes, Bytes)
  ColorEditor(Bytes, Bytes)
}

///|
#derive(Eq)
priv struct Chrome {
  surface : Surface
  hovered : String
  clipboard_busy : Bool
  clipboard_error : Bool
  focused : Bool
  rail : String
  rail_retiring : Int32
  menu : @menu.State
  menu_pointer : Bool
  address : String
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
  Input(@browser.InputEvent)
  Menu(@menu.Event)
  Clipboard(String)
  ClipboardDone(Bool)
  Event(String)
  Action(String)
  Address(String)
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
) -> Array[Choice] {
  let items = [
    (
      "paragraph", "editor.paragraph", "editor.paragraphHint", "paragraph", "text paragraph 正文 文本",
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
      "image", "editor.image", "editor.imageHint", "image", "image picture photo 图片 图像",
    ),
    (
      "divider", "editor.divider", "editor.dividerHint", "divider", "divider separator horizontal rule 分割线 分隔线",
    ),
  ]
  let query = query.to_lower()
  items
  .iter()
  .filter_map(item => {
    let (id, key, hint, icon, search) = item
    if id == "image" && !images {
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
fn slash_state(snapshot : @core.Snapshot) -> Surface {
  if snapshot.selection.anchor != snapshot.selection.focus {
    return Closed
  }
  let leaf = active_leaf(snapshot)
  if leaf.kind is CodeBlock(_) || leaf.kind.is_atomic() {
    return Closed
  }
  let prefix = leaf.text[:snapshot.selection.focus.offset].to_owned()
  if prefix.has_prefix("/") && !prefix.contains(" ") && prefix.length() <= 40 {
    Slash(
      leaf.id,
      prefix[1:].to_owned(),
      leaf.start,
      leaf.start + prefix.length(),
    )
  } else {
    Closed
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
          "bulleted-list" => BulletedList
          "numbered-list" => NumberedList
          "code-block" => CodeBlock("moonbit")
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
  images~ : Bool = false,
) -> Array[Choice] {
  match chrome.surface {
    Slash(_, query, _, _) => block_choices(language, query~, images~)
    BlockMenu(block) => {
      if snapshot.document.block(block) is Some(Quote(_, _)) {
        let actions = [
          Choice::{
            id: "unwrap",
            label: @i18n.text(language, "editor.unwrapContainer"),
            detail: "",
            icon: "paragraph",
          },
        ]
        for
          (id, key, icon, after) in [
            ("move-up", "editor.moveUp", "up", false),
            ("move-down", "editor.moveDown", "down", true),
          ] {
          if snapshot.document.block_move_target(block, after) is Some(_) {
            actions.push({
              id,
              label: @i18n.text(language, key),
              detail: "",
              icon,
            })
          }
        }
        actions.append([
          {
            id: "duplicate",
            label: @i18n.text(language, "editor.duplicateBlock"),
            detail: "",
            icon: "copy",
          },
          {
            id: "delete",
            label: @i18n.text(language, "editor.deleteBlock"),
            detail: "",
            icon: "delete",
          },
        ])
        return actions
      }
      guard snapshot.document
        .leaves()
        .iter()
        .find_first(leaf => leaf.id == block)
        is Some(leaf) else {
        return []
      }
      block_action_ids(snapshot, leaf).map(id => {
        let (label, detail, icon) = match id {
          "turn" => ("editor.turnInto", "", "paragraph")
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
    _ => []
  }
}

///|
fn link_range(snapshot : @core.Snapshot) -> (Int32, Int32) {
  let start = snapshot.document.offset_of(snapshot.selection.anchor)
  let end = snapshot.document.offset_of(snapshot.selection.focus)
  if start != end {
    return (start, end)
  }
  let leaf = active_leaf(snapshot)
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
  for (left, right, _) in spans {
    if start >= left && start <= right {
      return (left, right)
    }
  }
  (start, end)
}
