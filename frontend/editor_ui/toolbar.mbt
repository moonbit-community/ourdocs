///|
fn selection_toolbar(
  language : String,
  view : @collab.View,
  last_color : ColorChoice,
  emit : @rabbita.Emit[ChromeMsg],
  colors_open~ : Bool = false,
  clipboard_busy~ : Bool = false,
  clipboard_error~ : Bool = false,
) -> @html.Html {
  let marks = view.snapshot.selection_marks()
  let disabled = view.read_only ||
    view.composing ||
    selection_context(view.snapshot) != RichText
  let axis_tables : Set[String] = Set([])
  for leaf in view.snapshot.selected_leaves() {
    if block_table_owner(view.snapshot, leaf.id) is Some(table) {
      axis_tables.add(table)
    }
  }
  let toolbar = @html.div(
    class="editor-floating editor-formatting-stack",
    attrs=panel_attrs("selection")
      .data_set("hover-lock", "")
      .data_set(
        "retain-table-axes",
        @json.to_json(axis_tables.to_array()).stringify(),
      )
      .data_set(
        "selection-direction",
        if view.snapshot.document.offset_of(view.snapshot.selection.anchor) <=
          view.snapshot.document.offset_of(view.snapshot.selection.focus) {
          "forward"
        } else {
          "backward"
        },
      ),
    [
      @html.div(
        class="editor-selection-toolbar",
        attrs=@html.Attrs::build()
          .role("toolbar")
          .aria_label(@i18n.text(language, "editor.toolbar")),
        [
          if selection_context(view.snapshot) == RichText {
            @html.fragment([
              inline_format_tools(
                language,
                marks,
                disabled,
                emit.map(action => Action(action)),
              ),
              @html.button(
                class="editor-tool",
                disabled~,
                title=@i18n.text(language, "editor.link"),
                on_click=emit(Action("link")),
                attrs=@html.Attrs::build()
                  .aria_label(@i18n.text(language, "editor.link"))
                  .aria_keyshortcuts("Control+k Meta+k"),
                glyph("link"),
              ),
              @html.span(
                class="editor-tool-divider",
                attrs=@html.Attrs::build().aria_hidden("true"),
                @html.nothing,
              ),
              color_split_button(
                language,
                marks,
                last_color,
                colors_open,
                disabled,
                emit.map(action => Action(action)),
              ),
            ])
          } else {
            @html.nothing
          },
          if selection_context(view.snapshot) == RichText {
            @html.span(
              class="editor-tool-divider",
              attrs=@html.Attrs::build().aria_hidden("true"),
              @html.nothing,
            )
          } else {
            @html.nothing
          },
          ..["cut", "copy", "paste"].map(action => {
            @html.button(
              class="editor-tool",
              disabled=view.read_only || view.composing || clipboard_busy,
              title=@i18n.text(language, "editor." + action),
              on_click=emit(Clipboard(action)),
              attrs=@html.Attrs::build()
                .aria_label(@i18n.text(language, "editor." + action))
                .data_set("clipboard-action", action),
              glyph(action),
            )
          }),
        ],
      ),
      if clipboard_error {
        @html.p(
          class="editor-clipboard-error",
          attrs=@html.Attrs::build().role("alert"),
          @i18n.text(language, "editor.clipboardFailed"),
        )
      } else {
        @html.nothing
      },
    ],
  )
  @html.fragment([
    toolbar,
    if colors_open {
      color_popover(language, view.snapshot, emit)
    } else {
      @html.nothing
    },
  ])
}

///|
fn format_tool(
  language : String,
  key : String,
  action : String,
  visual : @html.Html,
  pressed : Bool,
  disabled : Bool,
  emit : @rabbita.Emit[String],
) -> @html.Html {
  @html.button(
    class="editor-tool",
    disabled~,
    title=@i18n.text(language, key),
    on_click=emit(action),
    attrs=@html.Attrs::build()
      .aria_label(@i18n.text(language, key))
      .data_set("format-action", action)
      .aria_keyshortcuts(
        match action {
          "bold" => "Control+b Meta+b"
          "italic" => "Control+i Meta+i"
          "underline" => "Control+u Meta+u"
          _ => ""
        },
      )
      .aria_pressed(if pressed { "true" } else { "false" }),
    visual,
  )
}
