///|
fn workspace_view(
  data : SpaceData,
  language : String,
  create : @html.Html,
) -> @html.Html {
  div(class="workspace-content", [
    div(class="workspace-heading", [
      span(class="heading-icon", icon("folder")),
      h1(data.space.name),
      p(data.space.description),
    ]),
    section(class="documents-section", [
      div(class="section-heading", [
        h2(@i18n.text(language, "documents.all")),
        span(
          class="document-count",
          @i18n.text(language, "documents.count", count=data.documents.length()),
        ),
        create,
      ]),
      if data.documents.is_empty() {
        div(class="empty-state", [
          icon("document"),
          h2(@i18n.text(language, "documents.empty.title")),
          p(@i18n.text(language, "documents.empty.description")),
        ])
      } else {
        table(class="document-table", [
          thead([
            tr([
              th(scope=Col, @i18n.text(language, "documents.name")),
              th(
                scope=Col,
                class="author-column",
                @i18n.text(language, "documents.owner"),
              ),
              th(
                scope=Col,
                class="date-column",
                @i18n.text(language, "documents.updated"),
              ),
              th(
                scope=Col,
                class="arrow-column",
                span(class="sr-only", @i18n.text(language, "documents.open")),
              ),
            ]),
          ]),
          tbody(
            [
              for doc in data.documents => {
                tr([
                  td([
                    a(
                      class="document-title-link",
                      href="/documents/\{encoded(doc.id)}",
                      [
                        span(class="file-icon", icon("document")),
                        div([@html.strong(doc.title), p(doc.summary)]),
                      ],
                    ),
                  ]),
                  td(class="author-column", doc.author),
                  td(
                    class="date-column",
                    short_date(doc.updated_at, @i18n.locale(language).tag),
                  ),
                  td(class="arrow-column", icon("arrow")),
                ])
              }
            ],
          ),
        ])
      },
    ]),
    p(class="workspace-footnote", [
      icon("lock"),
      span(@i18n.text(language, "documents.membersOnly")),
    ]),
  ])
}
