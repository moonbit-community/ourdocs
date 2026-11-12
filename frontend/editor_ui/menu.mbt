///|
fn menu_option(
  item : Choice,
  index : Int32,
  selected : Int32,
  emit : @rabbita.Emit[ChromeMsg],
  submenu~ : Bool = false,
) -> @html.Html {
  let attrs = @html.Attrs::build()
    .role("option")
    .aria_selected(if index == selected { "true" } else { "false" })
    .data_set("command-id", item.id)
  let attrs = if item.id == "turn" {
    attrs
    .aria_haspopup("listbox")
    .aria_expanded(if submenu { "true" } else { "false" })
  } else {
    attrs
  }
  @html.button(
    class=if index == selected || (item.id == "turn" && submenu) {
      "editor-menu-item active"
    } else {
      "editor-menu-item"
    },
    on_click=emit(Action(item.id)),
    attrs~,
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
      if item.id == "turn" {
        @html.span(class="editor-menu-chevron", glyph("right"))
      } else {
        @html.nothing
      },
    ],
  )
}

///|
fn command_menu(
  state : Chrome,
  language : String,
  snapshot : @core.Snapshot,
  emit : @rabbita.Emit[ChromeMsg],
  images : Bool,
) -> @html.Html {
  let submenu = state.surface is TypeMenu(_)
  let primary = if state.surface is TypeMenu(block) {
    { ..state, surface: BlockMenu(block), }
  } else {
    state
  }
  let items = menu_items(primary, language, snapshot, images~)
  let block = match state.surface {
    BlockMenu(block) | TypeMenu(block) => block
    _ => ""
  }
  let current = snapshot.document
    .leaves()
    .iter()
    .find_first(leaf => leaf.id == block)
  @html.div(
    class="editor-floating editor-command-menu",
    attrs=panel_attrs("menu")
      .data_set("anchor-block", block)
      .data_set("command-menu", "")
      .role("listbox")
      .aria_label(
        @i18n.text(
          language,
          if block.is_empty() {
            "editor.blockTypes"
          } else {
            "editor.blockActions"
          },
        ),
      ),
    [
      @html.div(class="editor-menu-heading", [
        if current is Some(leaf) {
          glyph(block_type(snapshot, leaf))
        } else {
          @html.nothing
        },
        @html.text(
          if current is Some(leaf) {
            @i18n.text(language, block_type_label(block_type(snapshot, leaf)))
          } else {
            @i18n.text(language, "editor.insertBlock")
          },
        ),
      ]),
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
          menu_option(
            item,
            index,
            if submenu {
              -1
            } else {
              state.selected
            },
            emit,
            submenu~,
          )
        }),
      ),
      @html.div(
        class="editor-menu-footer",
        @i18n.text(
          language,
          if block.is_empty() {
            "editor.menuKeys"
          } else {
            "editor.blockMenuKeys"
          },
        ),
      ),
      if submenu {
        @html.div(
          class="editor-floating editor-type-menu",
          attrs=@html.Attrs::build()
            .data_set("type-menu", "")
            .role("listbox")
            .aria_label(@i18n.text(language, "editor.turnInto")),
          [
            @html.div(
              class="editor-menu-heading",
              @i18n.text(language, "editor.turnInto"),
            ),
            @html.div(
              class="editor-menu-items",
              menu_items(state, language, snapshot).mapi((index, item) => {
                menu_option(item, index, state.selected, emit)
              }),
            ),
          ],
        )
      } else {
        @html.nothing
      },
    ],
  )
}
