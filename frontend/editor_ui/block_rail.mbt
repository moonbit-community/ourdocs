///|
/// Selection controls replace block affordances until the selection is dismissed.
fn Surface::hides_block_handle(self : Surface) -> Bool {
  self is Selection || self is ColorEditor(_, _) || self is LinkEditor(_, _)
}

///|
/// An open block menu pins its handle; otherwise hover owns its target.
fn rail_blocks(state : Chrome, snapshot : @core.Snapshot) -> Array[String] {
  if state.surface.hides_block_handle() {
    return []
  }
  let valid = snapshot.document.block_ids()
  let menu = match state.surface {
    BlockMenu(id) => id
    _ => ""
  }
  for id in [menu, state.hovered] {
    if valid.contains(id) && snapshot.document.table(id) is None {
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
  if state.surface.hides_block_handle() {
    return { ..state, hovered: "", rail: "", rail_retiring: 0, }
  }
  let desired = rail_blocks(state, snapshot).get(0).unwrap_or("")
  if !desired.is_empty() {
    return { ..state, rail: desired, rail_retiring: 0, }
  }
  if state.rail.is_empty() || snapshot.document.block(state.rail) is None {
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
  if disabled || state.surface.hides_block_handle() {
    return @html.nothing
  }
  @html.fragment(
    (if state.rail.is_empty() { [] } else { [state.rail] }).map(block => {
      guard snapshot.document.block(block) is Some(node) else {
        return @html.nothing
      }
      let type_ = match node {
        Quote(_, _) => "quote"
        Table(_, _) => "table"
        _ => block_type(snapshot, snapshot.document.block_leaves(block)[0])
      }
      @html.div(
        class="editor-block-rail",
        attrs=@html.Attrs::build()
          .data_set("block-rail", block)
          .data_set(
            "table-owner",
            block_table_owner(snapshot, block).unwrap_or(""),
          )
          .data_set("hover-affordance", "")
          .data_set(
            "hover-pinned",
            (state.surface == BlockMenu(block)).to_string(),
          )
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
              .data_set("menu-open-on", "click")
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
