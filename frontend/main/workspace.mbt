///|
fn workspace_view(
  data : SpaceData,
  language : String,
  create : @html.Html,
  management : DocumentManagement,
  emit : @rabbita.Emit[DocumentManagementMsg],
  reordering : Bool,
  toggle_reordering : @rabbita.Cmd,
) -> @html.Html {
  let rows : Map[String, @html.Html] = Map([])
  for doc in data.documents {
    rows[doc.id] = tr(attrs=Attrs::build().attribute("data-sort-id", doc.id), [
      td(
        class="document-grip-cell",
        document_grip(doc, language, management.busy),
      ),
      td([
        a(class="document-title-link", href="/documents/" + encoded(doc.id), [
          span(class="file-icon", icon("document")),
          div([@html.strong(doc.title), p(doc.summary)]),
        ]),
      ]),
      td(class="author-column", doc.author),
      td(
        class="date-column",
        short_date(doc.updated_at, @i18n.locale(language).tag),
      ),
      td(
        class="document-action-column",
        document_actions(doc, language, management.busy, emit, "workspace"),
      ),
    ])
  }
  div(class="workspace-content workspace-index", [
    div(class="workspace-heading", [
      h1(data.space.name),
      if data.space.description.is_empty() {
        nothing
      } else {
        p(data.space.description)
      },
    ]),
    section(class="documents-section", [
      div(class="section-heading", [
        div(class="document-list-heading", [
          h2(@i18n.text(language, "documents.all")),
          span(
            class="document-count",
            @i18n.text(
              language,
              "documents.count",
              count=data.documents.length(),
            ),
          ),
        ]),
        div(class="document-list-actions", [
          if data.documents.length() > 1 {
            let label = @i18n.text(language, "documents.reorderMode")
            button(
              type_="button",
              class="icon-button document-reorder-toggle",
              attrs=Attrs::build()
                .aria_label(label)
                .aria_pressed(reordering.to_string())
                .aria_controls("workspace-documents")
                .data_set("tooltip", label),
              on_click=toggle_reordering,
              icon("grip"),
            )
          } else {
            nothing
          },
          create,
        ]),
      ]),
      if data.documents.is_empty() {
        div(class="empty-state", [
          icon("document"),
          h2(@i18n.text(language, "documents.empty.title")),
          p(@i18n.text(language, "documents.empty.description")),
        ])
      } else {
        table(
          class="document-table",
          attrs=Attrs::build()
            .id("workspace-documents")
            .attribute(
              "data-reordering",
              if reordering && data.documents.length() > 1 {
                "true"
              } else {
                "false"
              },
            ),
          [
            thead([
              tr([
                th(
                  scope=Col,
                  class="document-grip-cell",
                  span(
                    class="sr-only",
                    @i18n.text(language, "documents.reorderHint"),
                  ),
                ),
                th(
                  scope=Col,
                  class="document-name-column",
                  span(
                    class="document-column-label",
                    @i18n.text(language, "documents.name"),
                  ),
                ),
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
                  class="document-action-column",
                  span(
                    class="sr-only",
                    @i18n.text(language, "documents.actions"),
                  ),
                ),
              ]),
            ]),
            tbody(
              attrs=Attrs::build()
                .attribute("data-sort-scope", "documents")
                .aria_busy(management.busy.to_string()),
              rows,
            ),
          ],
        )
      },
    ]),
    a(
      class="workspace-trash-link",
      href="/spaces/" + encoded(data.space.id) + "/trash",
      attrs=Attrs::build().on_click(_ => emit(LoadTrash)),
      [icon("trash"), span(@i18n.text(language, "documents.trash"))],
    ),
    p(class="workspace-footnote", [
      icon("lock"),
      span(@i18n.text(language, "documents.membersOnly")),
    ]),
  ])
}
