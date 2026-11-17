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
) -> @html.Html {
  let space_name = space.map(s => s.name).unwrap_or("ourdocs")
  let space_path = space.map(s => "/spaces/\{encoded(s.id)}").unwrap_or("/")
  aside(class="sidebar", [
    brand(),
    div(class="space-identity", [
      span(class="space-avatar", "O"),
      div([
        @html.strong(space_name),
        span(
          class="space-caption",
          @i18n.text(language, "navigation.sharedWorkspace"),
        ),
      ]),
    ]),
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
          [
            for doc in documents => {
              a(
                class=if document_id == Some(encoded(doc.id)) {
                  "nav-link document-link selected"
                } else {
                  "nav-link document-link"
                },
                href="/documents/\{encoded(doc.id)}",
                title=doc.title,
                [icon("document"), span(doc.title)],
              )
            }
          ],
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
        span(class="user-avatar", user.username[0:1].to_owned().to_upper()),
        div(class="user-info", [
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
