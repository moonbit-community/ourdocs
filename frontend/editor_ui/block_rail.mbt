///|
/// An open menu pins its handle; otherwise hover wins over the editing target.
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
  for id in [menu, state.hovered, focused] {
    if valid.contains(id) {
      return [id]
    }
  }
  []
}

///|
/// Presence keeps a single retiring node long enough for a cancellable CSS fade.
fn rail_presence(
  state : Chrome,
  snapshot : @core.Snapshot,
  tick : Bool,
) -> Chrome {
  let desired = rail_blocks(state, snapshot).get(0).unwrap_or("")
  if !desired.is_empty() {
    return { ..state, rail: desired, rail_retiring: 0, }
  }
  if state.rail.is_empty() ||
    !snapshot.document.leaves().any(leaf => leaf.id == state.rail) {
    return { ..state, rail: "", rail_retiring: 0, }
  }
  if state.rail_retiring == 0 {
    return { ..state, rail_retiring: 6, }
  }
  if !tick {
    return state
  }
  if state.rail_retiring <= 1 {
    { ..state, rail: "", rail_retiring: 0, }
  } else {
    { ..state, rail_retiring: state.rail_retiring - 1, }
  }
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
    (if state.rail.is_empty() { [] } else { [state.rail] }).map(block => {
      guard snapshot.document
        .leaves()
        .iter()
        .find_first(leaf => leaf.id == block)
        is Some(leaf) else {
        return @html.nothing
      }
      let type_ = block_type(snapshot, leaf)
      @html.div(
        class="editor-block-rail",
        attrs=@html.Attrs::build()
          .data_set("block-rail", block)
          .data_set(
            "presence",
            if state.rail_retiring > 0 {
              "retiring"
            } else {
              "shown"
            },
          )
          .aria_hidden((state.rail_retiring > 0).to_string()),
        [
          @html.button(
            class="editor-rail-button",
            disabled=state.rail_retiring > 0,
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
