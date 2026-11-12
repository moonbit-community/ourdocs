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
  if snapshot.supports_inline_formatting() {
    RichText
  } else if leaves.all(leaf => leaf.kind is CodeBlock(_)) {
    SourceText
  } else if leaves.all(leaf => leaf.kind.is_atomic()) {
    Objects
  } else {
    Mixed
  }
}

///|
/// One semantic identity drives handle icons, menu labels and conversion rules.
fn block_type(snapshot : @core.Snapshot, leaf : @core.Leaf) -> String {
  match leaf.kind.list_base() {
    Image(_) => "image"
    Divider => "divider"
    CodeBlock(_) => "code-block"
    Heading(1) => "heading1"
    Heading(2) => "heading2"
    Heading(_) => "heading3"
    BulletedList => "bulleted-list"
    NumberedList => "numbered-list"
    _ if !snapshot.document.quote_paths()[leaf.id].is_empty() => "quote"
    _ => "paragraph"
  }
}

///|
fn block_type_label(type_ : String) -> String {
  match type_ {
    "heading1" => "editor.heading1"
    "heading2" => "editor.heading2"
    "heading3" => "editor.heading3"
    "bulleted-list" => "editor.bulletedList"
    "numbered-list" => "editor.numberedList"
    "code-block" => "editor.codeBlock"
    "image" => "editor.image"
    "divider" => "editor.divider"
    "quote" => "editor.quote"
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
      "paragraph", "heading1", "heading2", "heading3", "quote", "bulleted-list",
      "numbered-list", "code-block",
    ].filter(id => {
      (
        id != block_type(snapshot, leaf) ||
        (id != "quote" && !snapshot.document.quote_paths()[leaf.id].is_empty())
      ) &&
      (id != "quote" || snapshot.document.quote_paths()[leaf.id].is_empty())
    })
  }
}

///|
fn block_action_ids(
  snapshot : @core.Snapshot,
  leaf : @core.Leaf,
) -> Array[String] {
  let ids = []
  if !conversion_ids(snapshot, leaf).is_empty() {
    ids.push("turn")
  }
  if leaf.kind.is_list() {
    if snapshot.document.can_indent_list(leaf.id) {
      ids.push("indent-list")
    }
    ids.push("outdent-list")
  }
  if snapshot.document.list_move_target(leaf.id, false) is Some(_) {
    ids.push("move-up")
  }
  if snapshot.document.list_move_target(leaf.id, true) is Some(_) {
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
) -> Array[@menu.Item] {
  menu_items(chrome, language, snapshot, images~).map(choice => {
    let children = if choice.id == "turn" && chrome.surface is BlockMenu(block) {
      match
        snapshot.document.leaves().iter().find_first(leaf => leaf.id == block) {
        Some(leaf) => {
          let allowed = conversion_ids(snapshot, leaf)
          block_choices(language)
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
      default_action=if choice.id == "insert" || choice.id == "insert-before" {
        Some(choice.id + ":paragraph")
      } else {
        None
      },
    )
  })
}
