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
