///|
fn reader_component(
  id : String,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
  select_space : @rabbita.Emit[(String) -> String],
  on_saved : @rabbita.Emit[(String, String)],
) -> @rabbita.Val[@html.Html] {
  let (data, refresh) : (@rabbita.Val[LoadState[DocumentData]], _) = resource_component(
    "/api/documents/\{id}",
    expired,
    loaded=doc => select_space(_ => encoded(doc.document.space_id)),
  )
  data.switch_by(
    data => {
      match data {
        Pending => language.view(language => loading_view(language, false))
        Ready(data) => document_editor_component(data, language, on_saved)
        Unavailable(error) =>
          language.view(language => {
            failure_view(language, error, refresh(Refresh))
          })
      }
    },
    by=data => {
      match data {
        Pending => "pending"
        Ready(_) => "ready"
        Unavailable(error) => error
      }
    },
  )
}
