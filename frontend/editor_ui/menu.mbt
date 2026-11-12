///|
fn command_menu(
  state : Chrome,
  language : String,
  snapshot : @core.Snapshot,
  emit : @rabbita.Emit[ChromeMsg],
  images : Bool,
) -> @html.Html {
  let items = menu_items(state, language, snapshot, images~)
  @html.div(
    class="editor-floating editor-command-menu",
    attrs=panel_attrs("menu")
      .data_set(
        "anchor-block",
        match state.surface {
          BlockMenu(block) => block
          InsertMenu(block) =>
            if block.is_empty() {
              snapshot.selection.focus.block
            } else {
              block
            }
          _ => ""
        },
      )
      .data_set("command-menu", "")
      .role("listbox")
      .aria_label(@i18n.text(language, "editor.blockTypes")),
    [
      @html.div(
        class="editor-menu-heading",
        @i18n.text(
          language,
          if state.surface is Slash(_, _, _, _) ||
            state.surface is InsertMenu(_) {
            "editor.insertBlock"
          } else {
            "editor.blockActions"
          },
        ),
      ),
      if items.is_empty() {
        @html.p(
          class="editor-menu-empty",
          @i18n.text(language, "editor.noResults"),
        )
      } else {
        @html.nothing
      },
      @html.div(
        class="editor-menu-items",
        items.mapi((index, item) => {
          @html.button(
            class=if index == state.selected {
              "editor-menu-item active"
            } else {
              "editor-menu-item"
            },
            on_click=emit(Action(item.id)),
            attrs=@html.Attrs::build()
              .role("option")
              .aria_selected(
                if index == state.selected {
                  "true"
                } else {
                  "false"
                },
              )
              .data_set("command-id", item.id),
            [
              @html.span(class="editor-menu-icon", glyph(item.icon)),
              @html.span(class="editor-menu-copy", [
                @html.span(class="editor-menu-label", item.label),
                if item.detail.is_empty() {
                  @html.nothing
                } else {
                  @html.span(class="editor-menu-detail", item.detail)
                },
              ]),
            ],
          )
        }),
      ),
      @html.div(
        class="editor-menu-footer",
        @i18n.text(language, "editor.menuKeys"),
      ),
    ],
  )
}
