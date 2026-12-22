///|
#derive(Eq)
priv enum SelectionContext {
  Caret
  RichText
  SourceText
  Objects
  Mixed
}

///|
fn selection_context(snapshot : @core.Snapshot) -> SelectionContext {
  if snapshot.selection.anchor == snapshot.selection.focus {
    return Caret
  }
  let leaves = snapshot.selected_leaves()
  let crosses_blocks = snapshot.selection.anchor.block !=
    snapshot.selection.focus.block
  if snapshot.supports_inline_formatting() {
    RichText
  } else if leaves.all(leaf => {
      leaf.kind.is_atomic() || (crosses_blocks && leaf.kind.is_code())
    }) {
    Objects
  } else if leaves.all(leaf => leaf.kind.is_code()) {
    SourceText
  } else {
    Mixed
  }
}

///|
/// Contextual controls retain the axes of their structural table owner.
fn block_table_owner(snapshot : @core.Snapshot, block : String) -> String? {
  if snapshot.document.table(block) is Some(_) {
    Some(block)
  } else {
    snapshot.document.table_location(block).map(location => location.0)
  }
}

///|
/// One semantic identity drives handle icons, menu labels and conversion rules.
fn block_type(_snapshot : @core.Snapshot, leaf : @core.Leaf) -> String {
  match leaf.kind.list_base() {
    Image(_) => "image"
    Attachment(_) => "attachment"
    Divider => "divider"
    MathBlock(_) => "math-block"
    kind if kind.is_code() => "code-block"
    Heading(1) => "heading1"
    Heading(2) => "heading2"
    Heading(3) => "heading3"
    Heading(_) => "heading4"
    BulletedList => "bulleted-list"
    NumberedList => "numbered-list"
    Todo(_, _) | ScheduledTodo(_, _, _) => "todo-list"
    _ => "paragraph"
  }
}

///|
fn block_type_label(type_ : String) -> String {
  match type_ {
    "heading1" => "editor.heading1"
    "heading2" => "editor.heading2"
    "heading3" => "editor.heading3"
    "heading4" => "editor.heading4"
    "bulleted-list" => "editor.bulletedList"
    "numbered-list" => "editor.numberedList"
    "todo-list" => "editor.todoList"
    "code-block" => "editor.codeBlock"
    "image" => "editor.image"
    "attachment" => "editor.attachment"
    "divider" => "editor.divider"
    "math-block" => "editor.mathBlock"
    "quote" => "editor.quote"
    "table" => "editor.table"
    _ => "editor.paragraph"
  }
}

///|
/// Text conversions preserve source; atomic media is never replaced by a type action.
fn conversion_ids(
  snapshot : @core.Snapshot,
  leaf : @core.Leaf,
) -> Array[String] {
  if leaf.kind.is_atomic() {
    []
  } else {
    [
      "paragraph", "heading1", "heading2", "heading3", "heading4", "quote", "bulleted-list",
      "numbered-list", "todo-list", "code-block",
    ].filter(id => {
      id != block_type(snapshot, leaf) &&
      (id != "quote" || snapshot.document.quote_paths()[leaf.id].is_empty())
    })
  }
}

///|
fn node_action_ids(
  snapshot : @core.Snapshot,
  block : String,
  folded~ : Bool = false,
) -> Array[String] {
  guard snapshot.document.block(block) is Some(node) else { return [] }
  let ids = []
  match node {
    Table(_, _) =>
      ids.append([
        "table-header-row", "table-header-column", "table-alignment", "table-reset-row-heights",
      ])
    Quote(_, _) => ids.push("unwrap")
    Text(_, Image(_), _) => ids.append(["image-alignment", "image-hidpi"])
    Text(_, kind, _) => {
      if kind.is_todo() {
        ids.push("todo-due")
      }
      if kind is Heading(_) &&
        snapshot.document.heading_section(block).length() > 1 {
        ids.push(if folded { "expand-section" } else { "collapse-section" })
      }
      let leaf = snapshot.document.block_leaves(block)[0]
      if kind is MathBlock(_) {
        ids.push("edit-math-block")
      } else if !conversion_ids(snapshot, leaf).is_empty() {
        ids.push("turn")
      }
      if kind.is_list() {
        ids.push("open-list-content")
        if snapshot.document.can_indent_list(block) {
          ids.push("indent-list")
        }
        ids.push("outdent-list")
      }
    }
  }
  if snapshot.document.block_move_target(block, false) is Some(_) {
    ids.push("move-up")
  }
  if snapshot.document.block_move_target(block, true) is Some(_) {
    ids.push("move-down")
  }
  ids.append(["insert-before", "insert", "duplicate", "delete"])
  ids
}

///|
fn command_tree(
  chrome : Chrome,
  language : String,
  snapshot : @core.Snapshot,
  images~ : Bool = false,
  mentions~ : Bool = false,
  folded~ : Set[String] = Set([]),
) -> Array[@menu.Item] {
  if chrome.surface is Slash(_, query, start, _) {
    let blocks = if start == active_leaf(snapshot).start {
      block_choices(language, query~, images~)
    } else {
      []
    }
    let items = command_choices(chrome.surface, blocks, language, snapshot)
    let inline = inline_choices(
      language,
      query,
      mentions,
      todo=active_leaf(snapshot).kind.is_todo(),
    )
    if !inline.is_empty() && !items.is_empty() {
      items.push(
        @menu.Item::separator(
          label=@i18n.text(language, "editor.inlineElements"),
        ),
      )
    }
    items.append(command_choices(chrome.surface, inline, language, snapshot))
    return items
  }
  command_choices(
    match chrome.surface {
      SelectionMenu(block) => BlockMenu(block)
      surface => surface
    },
    menu_items(chrome, language, snapshot, folded~),
    language,
    snapshot,
    images~,
  )
}

///|
fn block_alignment_choices(
  language : String,
  block_type : String,
  centered : Bool,
) -> Array[@menu.Item] {
  [
    @menu.Item::new(
      block_type + "-align-left",
      @i18n.text(language, "editor.alignLeft"),
      icon="align-left",
      checked=Some(!centered),
      radio=true,
    ),
    @menu.Item::new(
      block_type + "-align-center",
      @i18n.text(language, "editor.alignCenter"),
      icon="align-center",
      checked=Some(centered),
      radio=true,
    ),
  ]
}

///|
fn command_choices(
  surface : Surface,
  choices : Array[Choice],
  language : String,
  snapshot : @core.Snapshot,
  images~ : Bool = false,
) -> Array[@menu.Item] {
  choices.map(choice => {
    let children = if choice.id == "turn" && surface is BlockMenu(block) {
      match
        snapshot.document.leaves().iter().find_first(leaf => leaf.id == block) {
        Some(leaf) => {
          let allowed = conversion_ids(snapshot, leaf)
          block_choices(language, document_heading=true)
          .filter(item => allowed.contains(item.id))
          .map(item => {
            @menu.Item::new(
              item.id,
              item.label,
              detail=item.detail,
              icon=item.icon,
            )
          })
        }
        None => []
      }
    } else if choice.id == "table-alignment" && surface is BlockMenu(block) {
      snapshot.document
      .table(block)
      .map(table => {
        block_alignment_choices(language, "table", table.alignment is Center)
      })
      .unwrap_or([])
    } else if choice.id == "image-alignment" &&
      surface is BlockMenu(block) &&
      snapshot.document.block(block) is Some(Text(_, Image(attrs), _)) {
      block_alignment_choices(
        language,
        "image",
        attrs.block_alignment() is Center,
      )
    } else if choice.id == "insert" || choice.id == "insert-before" {
      block_choices(language, images~).map(item => {
        @menu.Item::new(
          choice.id + ":" + item.id,
          item.label,
          detail=item.detail,
          icon=item.icon,
        )
      })
    } else {
      []
    }
    @menu.Item::new(
      choice.id,
      choice.label,
      detail=choice.detail,
      icon=choice.icon,
      children~,
      checked=match surface {
        BlockMenu(block) if choice.id == "image-hidpi" &&
          snapshot.document.block(block) is Some(Text(_, Image(attrs), _)) =>
          Some(attrs.is_hi_dpi())
        BlockMenu(block) =>
          snapshot.document
          .table(block)
          .bind(table => {
            match choice.id {
              "table-header-row" => Some(table.header_row)
              "table-header-column" => Some(table.header_column)
              _ => None
            }
          })
        _ => None
      },
      default_action=if choice.id == "insert" || choice.id == "insert-before" {
        Some(choice.id + ":paragraph")
      } else {
        None
      },
    )
  })
}

///|
/// Whole-object actions derive their target from the logical selection.
fn selected_object_block(snapshot : @core.Snapshot) -> String? {
  guard selection_context(snapshot) == Objects else { return None }
  match snapshot.selected_leaves() {
    [leaf] => Some(leaf.id)
    _ => None
  }
}

///|
fn selection_delete_command(snapshot : @core.Snapshot) -> @core.Command? {
  if selection_context(snapshot) == Objects {
    return Some(Backspace)
  }
  guard snapshot.document.blocks is [Text(block, kind, runs)] && kind.is_code() else {
    return None
  }
  let { anchor, focus, } = snapshot.selection
  let end = runs.fold(init=0, (length, run) => length + run.text.length())
  guard end > 0 && anchor.block == block && focus.block == block else {
    return None
  }
  if (anchor.offset == 0 && focus.offset == end) ||
    (focus.offset == 0 && anchor.offset == end) {
    Some(DeleteBlock(block))
  } else {
    None
  }
}
