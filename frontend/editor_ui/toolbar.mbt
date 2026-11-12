///|
fn selection_toolbar(
  language : String,
  view : @collab.View,
  last_color : ColorChoice,
  emit : @rabbita.Emit[ChromeMsg],
  colors_open~ : Bool = false,
) -> @html.Html {
  let leaf = active_leaf(view.snapshot)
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
    attrs=panel_attrs("selection").data_set(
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
          @html.button(
            class="editor-tool editor-type-button",
            on_click=emit(Action("turn")),
            attrs=@html.Attrs::build().aria_label(
              @i18n.text(language, "editor.turnInto"),
            ),
            [
              @html.text(
                @i18n.text(
                  language,
                  match leaf.kind.list_base() {
                    Paragraph => "editor.paragraph"
                    Heading(1) => "editor.heading1"
                    Heading(2) => "editor.heading2"
                    BulletedList => "editor.bulletedList"
                    NumberedList => "editor.numberedList"
                    CodeBlock(_) => "editor.codeBlock"
                    Divider => "editor.divider"
                    Image(_) => "editor.image"
                    _ => "editor.heading3"
                  },
                ),
              ),
              glyph("chevron"),
            ],
          ),
          @html.span(
            class="editor-tool-divider",
            attrs=@html.Attrs::build().aria_hidden("true"),
            @html.nothing,
          ),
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
        ],
      ),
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
