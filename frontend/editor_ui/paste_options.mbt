///|
fn paste_options(
  options : @browser.PasteOptions,
  language : String,
  emit : @rabbita.Emit[String],
) -> @html.Html {
  fn item(kind : String, key : String) -> @html.Html {
    @html.button(
      type_="button",
      class="editor-tool",
      attrs=@html.Attrs::build().data_set("paste-choice", kind),
      on_click=emit(kind),
      @html.text(@i18n.text(language, key)),
    )
  }
  @overlay.panel(
    class_="editor-floating editor-paste-options",
    attrs=panel_attrs("paste-options")
      .role("group")
      .aria_label(@i18n.text(language, "editor.pasteOptions"))
      .data_set("paste-options", "")
      .data_set("caret-offset", options.offset.to_string()),
    children=[
      if options.plain {
        item("plain", "editor.pastePlainText")
      } else {
        @html.nothing
      },
      if options.markdown {
        item("markdown", "editor.pasteMarkdown")
      } else {
        @html.nothing
      },
    ],
  )
}
