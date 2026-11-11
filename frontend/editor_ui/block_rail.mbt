///|
fn block_rail(
  state : Chrome,
  language : String,
  disabled : Bool,
  emit : @rabbita.Emit[ChromeMsg],
) -> @html.Html {
  if disabled || state.hovered.is_empty() || state.surface is LinkEditor(_, _) {
    return @html.nothing
  }
  @html.div(
    class="editor-block-rail",
    attrs=@html.Attrs::build().data_set("block-rail", state.hovered),
    [
      @html.button(
        class="editor-rail-button",
        title=@i18n.text(language, "editor.insertBelow"),
        on_click=emit(Action("insert-hovered")),
        attrs=@html.Attrs::build().aria_label(
          @i18n.text(language, "editor.insertBelow"),
        ),
        glyph("plus"),
      ),
      @html.button(
        class="editor-rail-button",
        title=@i18n.text(language, "editor.dragBlock"),
        on_click=emit(Action("block")),
        attrs=@html.Attrs::build()
          .aria_label(@i18n.text(language, "editor.blockActions"))
          .data_set("drag-handle", "")
          .aria_keyshortcuts("Alt+Shift+ArrowUp Alt+Shift+ArrowDown")
          .aria_haspopup("listbox")
          .aria_expanded(
            if state.surface is BlockMenu(_) {
              "true"
            } else {
              "false"
            },
          ),
        glyph("handle"),
      ),
    ],
  )
}
