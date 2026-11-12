///|
/// One handle: hover wins, then an open menu target, then the editing target.
fn rail_blocks(state : Chrome, snapshot : @core.Snapshot) -> Array[String] {
  let valid = snapshot.document.leaves().map(leaf => leaf.id)
  let menu = match state.surface {
    BlockMenu(id) => id
    _ => ""
  }
  let selected = snapshot.selected_leaves()
  let focused = if state.focused && selection_context(snapshot) == Caret {
    snapshot.selection.focus.block
  } else if state.focused &&
    selection_context(snapshot) == Objects &&
    selected.length() == 1 {
    selected[0].id
  } else {
    ""
  }
  for id in [state.hovered, menu, focused] {
    if valid.contains(id) {
      return [id]
    }
  }
  []
}

///|
fn block_rail(
  id : String,
  state : Chrome,
  snapshot : @core.Snapshot,
  language : String,
  disabled : Bool,
  emit : @rabbita.Emit[ChromeMsg],
) -> @html.Html {
  if disabled || state.surface is LinkEditor(_, _) {
    return @html.nothing
  }
  @html.fragment(
    rail_blocks(state, snapshot).map(block => {
      let leaf = snapshot.document
        .leaves()
        .iter()
        .find_first(leaf => leaf.id == block)
        .unwrap()
      let type_ = block_type(snapshot, leaf)
      @html.div(
        class="editor-block-rail",
        attrs=@html.Attrs::build().data_set("block-rail", block),
        [
          @html.button(
            class="editor-rail-button",
            title=@i18n.text(language, "editor.dragBlock"),
            on_click=emit(Action("block:" + block)),
            attrs=@html.Attrs::build()
              .aria_label(@i18n.text(language, "editor.blockActions"))
              .data_set("drag-handle", "")
              .data_set("menu-trigger", "\{id}-commands")
              .data_set("menu-target", block)
              .data_set("block-type", type_)
              .aria_keyshortcuts("Alt+Shift+ArrowUp Alt+Shift+ArrowDown")
              .aria_haspopup("menu")
              .aria_expanded(
                if state.surface == BlockMenu(block) {
                  "true"
                } else {
                  "false"
                },
              ),
            [
              @html.span(
                class="editor-rail-type",
                attrs=@html.Attrs::build().title(
                  @i18n.text(language, block_type_label(type_)),
                ),
                glyph(type_),
              ),
              glyph("handle"),
            ],
          ),
        ],
      )
    }),
  )
}
