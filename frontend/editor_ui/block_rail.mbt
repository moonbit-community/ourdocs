///|
/// Keep the editing target visible independently of the hovered block.
fn rail_blocks(state : Chrome, snapshot : @core.Snapshot) -> Array[String] {
  let ids : Array[String] = []
  match state.surface {
    BlockMenu(block) | TypeMenu(block) => ids.push(block)
    _ => ()
  }
  if state.focused {
    let selected = snapshot.selected_leaves()
    if selection_context(snapshot) == Caret ||
      (selection_context(snapshot) == Objects && selected.length() == 1) {
      ids.push(
        if selection_context(snapshot) == Objects {
          selected[0].id
        } else {
          snapshot.selection.focus.block
        },
      )
    }
  }
  if !state.hovered.is_empty() {
    ids.push(state.hovered)
  }
  let result : Array[String] = []
  for id in ids {
    if !result.contains(id) &&
      snapshot.document.leaves().any(leaf => leaf.id == id) {
      result.push(id)
    }
  }
  result
}

///|
fn block_rail(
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
              .data_set("block-type", type_)
              .aria_keyshortcuts("Alt+Shift+ArrowUp Alt+Shift+ArrowDown")
              .aria_haspopup("listbox")
              .aria_expanded(
                if state.surface == BlockMenu(block) ||
                  state.surface == TypeMenu(block) {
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
