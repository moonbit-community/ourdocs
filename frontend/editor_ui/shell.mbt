///|
/// Reusable editor composition. Placeholder text belongs to document rendering;
/// persistence, routes and account state stay outside.
pub fn view(
  editor : @browser.Editor,
  language : @rabbita.Val[String],
) -> @rabbita.Val[@html.Html] {
  let controls = chrome(editor, language)
  editor.view.map2(controls, (document, controls) => {
    @html.div(
      class="editor-composition",
      attrs=@html.Attrs::build().data_set("editor-ui", editor.id),
      [document, controls],
    )
  })
}
