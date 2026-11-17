///|
fn sidebar(
  user : User,
  language : String,
  space : Space?,
  documents : Array[Document],
  document_id : String?,
  at_workspace : Bool,
  busy : Bool,
  logout : @rabbita.Cmd,
  controls : @html.Html,
  management : DocumentManagement,
  document_actions_emit : @rabbita.Emit[DocumentManagementMsg],
) -> @html.Html {
  let space_path = space.map(s => "/spaces/\{encoded(s.id)}").unwrap_or("/")
  let rows : Map[String, @html.Html] = Map([])
  for doc in documents {
    rows[doc.id] = div(
      class="sidebar-document-row",
      attrs=Attrs::build().attribute("data-sort-id", doc.id),
      [
        document_grip(doc, language, management.busy),
        div(class="sidebar-document-content", [
          a(
            class=if document_id == Some(encoded(doc.id)) {
              "nav-link document-link selected"
            } else {
              "nav-link document-link"
            },
            href="/documents/" + encoded(doc.id),
            title=doc.title,
            [icon("document"), span(doc.title)],
          ),
          document_actions(
            doc,
            language,
            management.busy,
            document_actions_emit,
            "sidebar",
          ),
        ]),
      ],
    )
  }
  aside(class="sidebar", [
    brand(),
    controls,
    nav(
      attrs=Attrs::build().aria_label(@i18n.text(language, "navigation.label")),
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
      div(class="user-row", [
        a(
          class="profile-settings-link",
          href="/settings/profile",
          title=@i18n.text(language, "settings.personal"),
          attrs=Attrs::build().aria_label(
            @i18n.text(language, "settings.personal"),
          ),
          user_avatar(user, "user-avatar"),
        ),
        a(class="user-info", href="/settings/profile", [
          @html.strong(user.display_name),
          span("@\{user.username}"),
        ]),
        button(
          class="icon-button",
          title=@i18n.text(language, "auth.signOut"),
          disabled=busy,
          on_click=logout,
          attrs=Attrs::build().aria_label(@i18n.text(language, "auth.signOut")),
          icon("logout"),
        ),
      ]),
    ]),
  ])
}
