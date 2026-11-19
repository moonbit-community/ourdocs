///|
fn sidebar(
  language : String,
  space : Space?,
  documents : Array[Document],
  shared : Array[Document],
  document_id : String?,
  at_workspace : Bool,
  controls : @html.Html,
  management : DocumentManagement,
  document_actions_emit : @rabbita.Emit[DocumentManagementMsg],
  layout : SidebarLayout,
  layout_emit : @rabbita.Emit[SidebarMsg],
) -> @html.Html {
  let space_path = space.map(s => "/spaces/\{encoded(s.id)}").unwrap_or("/")
  let rows : Map[String, @html.Html] = Map([])
  for index, doc in documents {
    rows[doc.id] = div(
      class="sidebar-document-row",
      attrs=Attrs::build().attribute("data-sort-id", doc.id),
      [
        a(
          class=if document_id == Some(encoded(doc.id)) {
            "nav-link document-link selected"
          } else {
            "nav-link document-link"
          },
          href="/documents/" + encoded(doc.id),
          attrs=Attrs::build()
            .data_set("tooltip", doc.title)
            .attribute("data-sort-link", "")
            .draggable("false")
            .aria_keyshortcuts("Alt+Shift+ArrowUp Alt+Shift+ArrowDown"),
          [icon("document"), span(doc.title)],
        ),
        document_actions(
          doc,
          language,
          management.busy,
          document_actions_emit,
          "sidebar",
          move_steps=[
            ("up", index > 0),
            ("down", index + 1 < documents.length()),
          ],
        ),
      ],
    )
  }
  let attrs = Attrs::build()
    .id("workspace-sidebar")
    .aria_label(@i18n.text(language, "navigation.label"))
  aside(
    class="sidebar",
    hidden=layout.collapsed,
    attrs=if layout.collapsed { attrs.attribute("inert", "") } else { attrs },
    [
      div(class="sidebar-heading", [
        brand(),
        button(
          type_="button",
          class="icon-button sidebar-collapse",
          on_click=layout_emit(ToggleSidebar),
          attrs=Attrs::build()
            .aria_label(@i18n.text(language, "sidebar.collapse"))
            .aria_controls("workspace-sidebar")
            .aria_expanded("true")
            .data_set("sidebar-toggle", "collapse")
            .data_set("tooltip", @i18n.text(language, "sidebar.collapse")),
          icon("sidebar-collapse"),
        ),
      ]),
      nav(
        attrs=Attrs::build().aria_label(
          @i18n.text(language, "navigation.label"),
        ),
        [
          a(
            class=if at_workspace { "nav-link selected" } else { "nav-link" },
            href=space_path,
            [icon("home"), span(@i18n.text(language, "documents.all"))],
          ),
          p(class="nav-caption", @i18n.text(language, "navigation.documents")),
          div(
            class="sidebar-documents",
            attrs=Attrs::build()
              .attribute("data-sort-scope", "documents")
              .aria_busy(management.busy.to_string()),
            rows,
          ),
          a(
            class="nav-link document-trash-link",
            href=space_path + "/trash",
            attrs=Attrs::build().on_click(_ => document_actions_emit(LoadTrash)),
            [icon("trash"), span(@i18n.text(language, "documents.trash"))],
          ),
          if shared.is_empty() {
            nothing
          } else {
            div(
              class="shared-documents",
              attrs=Attrs::build().data_set("shared-documents", ""),
              [
                p(
                  class="nav-caption",
                  @i18n.text(language, "share.sharedWithMe"),
                ),
                div(
                  shared.map(doc => {
                    a(
                      class=if document_id == Some(encoded(doc.id)) {
                        "nav-link document-link selected"
                      } else {
                        "nav-link document-link"
                      },
                      href="/documents/" + encoded(doc.id),
                      attrs=Attrs::build().data_set("tooltip", doc.title),
                      [icon("document"), span(doc.title)],
                    )
                  }),
                ),
              ],
            )
          },
        ],
      ),
      div(class="sidebar-bottom", [
        div(class="preview-notice", [
          icon("lock"),
          div([
            @html.strong(@i18n.text(language, "preview.readOnly")),
            p(@i18n.text(language, "preview.description")),
          ]),
        ]),
        controls,
      ]),
      div(
        class="sidebar-resize-handle",
        attrs=Attrs::build()
          .role("separator")
          .tabindex(0)
          .aria_orientation("vertical")
          .aria_controls("workspace-sidebar")
          .aria_label(@i18n.text(language, "sidebar.resize"))
          .aria_valuemin(sidebar_min_width.to_string())
          .aria_valuemax(sidebar_max_width.to_string())
          .aria_valuenow(layout.width.unwrap_or(sidebar_base_width).to_string())
          .data_set("sidebar-resize", "")
          .data_set("tooltip", @i18n.text(language, "sidebar.resizeHint")),
        nothing,
      ),
    ],
  )
}
