///|
/// Reusable editor composition. Placeholder text belongs to document rendering;
/// persistence, routes and account state stay outside.
pub fn view(
  editor : @browser.Editor,
  language : @rabbita.Val[String],
  comment~ : @rabbita.Emit[Unit]? = None,
  mention~ : @rabbita.Emit[InlineTarget]? = None,
) -> @rabbita.Val[@html.Html] {
  let controls = chrome(editor, language, comment~, mention~)
  let tables = table_controls(editor, language)
  editor.view.view3(controls, tables, (document, controls, tables) => {
    @html.div(
      class="editor-composition",
      attrs=@html.Attrs::build().data_set("editor-ui", editor.id),
      [document, controls, tables],
    )
  })
}
