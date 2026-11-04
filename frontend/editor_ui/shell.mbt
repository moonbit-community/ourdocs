///|
/// Reusable editor composition: document rendering, component chrome and a
/// localized writing hint. Persistence, routes and account state stay outside.
pub fn view(
  editor : @browser.Editor,
  language : @rabbita.Val[String],
) -> @rabbita.Val[@html.Html] {
  let controls = chrome(editor, language)
  editor.view.view4(controls, language, editor.state, (
    document,
    controls,
    language,
    state,
  ) => {
    @html.div(
      class="editor-composition",
      attrs=@html.Attrs::build().data_set("editor-ui", editor.id),
      [
        controls,
        document,
        if state.read_only {
          @html.nothing
        } else {
          @html.p(
            class="editor-writing-hint",
            @i18n.text(language, "editor.writingHint"),
          )
        },
      ],
    )
  })
}
