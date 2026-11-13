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
  let active_color = mark_color(marks, last_color.is_background())
  let preview = mark_color_css(marks, last_color.is_background()).unwrap_or(
    last_color.css_value(),
  )
  let primary_label = @i18n.text(
    language,
    if active_color is Some(_) {
      if last_color.is_background() {
        "editor.clearBackground"
      } else {
        "editor.clearTextColor"
      }
    } else {
      "editor.applyColor"
    },
  )
  let disabled = view.read_only ||
    view.composing ||
    selection_context(view.snapshot) != RichText
  let toolbar = @html.div(
    class="editor-floating editor-formatting-stack",
    attrs=panel_attrs("selection")
      .data_set("hover-lock", "")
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
              format_tool(
                language,
                "editor.bold",
                "bold",
                @html.strong("B"),
                marks.contains(Bold),
                disabled,
                emit,
              ),
              format_tool(
                language,
                "editor.italic",
                "italic",
                @html.em("I"),
                marks.contains(Italic),
                disabled,
                emit,
              ),
              format_tool(
                language,
                "editor.underline",
                "underline",
                glyph("underline"),
                marks.contains(Underline),
                disabled,
                emit,
              ),
              format_tool(
                language,
                "editor.code",
                "code",
                @html.code("</>"),
                marks.contains(Code),
                disabled,
                emit,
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
              @html.div(
                class="editor-color-split",
                attrs=@html.Attrs::build()
                  .role("group")
                  .aria_label(@i18n.text(language, "editor.colors")),
                [
                  @html.button(
                    class="editor-tool editor-color-apply",
                    disabled~,
                    title=primary_label,
                    on_click=emit(Action("apply-color")),
                    attrs=@html.Attrs::build()
                      .aria_label(primary_label)
                      .aria_pressed(
                        if active_color is Some(_) {
                          "true"
                        } else {
                          "false"
                        },
                      ),
                    if last_color.is_background() {
                      @html.span(
                        class="editor-color-sample",
                        attrs=@html.Attrs::build()
                          .aria_hidden("true")
                          .style("color", "var(--blocks-ink, #1f2329)")
                          .style("background-color", preview),
                        glyph("text-color"),
                      )
                    } else {
                      text_color_sample(preview)
                    },
                  ),
                  @html.button(
                    class="editor-tool editor-color-menu",
                    disabled~,
                    title=@i18n.text(language, "editor.colors"),
                    on_click=emit(Action("colors")),
                    attrs=@html.Attrs::build()
                      .aria_label(@i18n.text(language, "editor.colors"))
                      .aria_haspopup("dialog")
                      .aria_expanded(if colors_open { "true" } else { "false" }),
                    glyph("chevron"),
                  ),
                ],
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
  emit : @rabbita.Emit[ChromeMsg],
) -> @html.Html {
  @html.button(
    class="editor-tool",
    disabled~,
    title=@i18n.text(language, key),
    on_click=emit(Action(action)),
    attrs=@html.Attrs::build()
      .aria_label(@i18n.text(language, key))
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
