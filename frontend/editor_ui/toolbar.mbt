///|
fn selection_toolbar(
  language : String,
  view : @collab.View,
  emit : @rabbita.Emit[ChromeMsg],
) -> @html.Html {
  let leaf = active_leaf(view.snapshot)
  let disabled = view.read_only ||
    view.composing ||
    leaf.kind is CodeBlock(_) ||
    leaf.kind == Divider
  @html.div(
    class="editor-floating editor-selection-toolbar",
    attrs=panel_attrs("selection")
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
        view.snapshot.marks.contains(Bold),
        disabled,
        emit,
      ),
      format_tool(
        language,
        "editor.italic",
        "italic",
        @html.em("I"),
        view.snapshot.marks.contains(Italic),
        disabled,
        emit,
      ),
      format_tool(
        language,
        "editor.code",
        "code",
        @html.code("</>"),
        view.snapshot.marks.contains(Code),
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
    ],
  )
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
      .aria_pressed(if pressed { "true" } else { "false" }),
    visual,
  )
}
