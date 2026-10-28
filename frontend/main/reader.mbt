///|
fn reader_component(
  id : String,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
  select_space : @rabbita.Emit[(String) -> String],
) -> @rabbita.Val[@html.Html] {
  let (data, refresh) : (@rabbita.Val[LoadState[DocumentData]], _) = resource_component(
    "/api/documents/\{id}",
    expired,
    loaded=doc => select_space(_ => encoded(doc.document.space_id)),
  )
  data.view2(language, (data, language) => {
    match data {
      Pending => loading_view(language, false)
      Ready(data) => reader_view(data, language)
      Unavailable(error) => failure_view(language, error, refresh(Refresh))
    }
  })
}

///|
fn reader_view(data : DocumentData, language : String) -> @html.Html {
  let doc = data.document

  div(class="reading-area", [
    article(class="document-paper", [
      span(class="reader-file-icon", icon("document")),
      h1(doc.title),
      div(class="document-meta", [
        span(class="author-dot", nothing),
        span(doc.author),
        span(class="meta-separator", "·"),
        span(
          @i18n.text(language, "reader.updated", params={
            "date": short_date(doc.updated_at, @i18n.locale(language).tag),
          }),
        ),
      ]),
      div(
        class="document-body",
        [
          for block in data.blocks => {
            p(
              attrs=Attrs::build().data_set("block-id", block.id),
              block.content,
            )
          }
        ],
      ),
      if data.blocks.is_empty() {
        p(class="muted", @i18n.text(language, "reader.empty"))
      } else {
        nothing
      },
      footer(class="document-footer", [
        icon("lock"),
        span(@i18n.text(language, "reader.readOnly")),
      ]),
    ]),
  ])
}
