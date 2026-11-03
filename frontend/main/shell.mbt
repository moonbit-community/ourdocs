///|
fn authenticated_component(
  user : User,
  session : @rabbita.Val[SessionState],
  emit : @rabbita.Emit[SessionMsg],
  path : @rabbita.Val[String],
  language : @rabbita.Val[String],
  locale : @rabbita.Val[@html.Html],
) -> @rabbita.Val[@html.Html] {
  let (selected_space, set_space) = @rabbita.create_variable(
    encoded(user.main_space_id),
  )
  let space_key = path.map2(selected_space, (path, selected) => {
    if path.has_prefix("/spaces/") && path.length() > 8 {
      path[8:].to_owned()
    } else {
      selected
    }
  })
  space_key.switch_by(
    id => {
      workspace_component(
        id, user, session, emit, path, language, locale, set_space,
      )
    },
    by=id => id,
  )
}

///|
fn workspace_component(
  id : String,
  user : User,
  session : @rabbita.Val[SessionState],
  emit : @rabbita.Emit[SessionMsg],
  path : @rabbita.Val[String],
  language : @rabbita.Val[String],
  locale : @rabbita.Val[@html.Html],
  select_space : @rabbita.Emit[(String) -> String],
) -> @rabbita.Val[@html.Html] {
  let (data, refresh) : (@rabbita.Val[LoadState[SpaceData]], _) = resource_component(
    "/api/spaces/\{id}/documents",
    emit(Expired),
  )
  let content = path.switch_by(
    current => {
      if document_id(current) is Some(id) {
        reader_component(
          id,
          language,
          emit(Expired),
          select_space,
          refresh.map(update => {
            Modify(data => {
              let (id, updated_at) = update
              {
                ..data,
                documents: data.documents.map(doc => {
                  if doc.id == id {
                    { ..doc, updated_at, }
                  } else {
                    doc
                  }
                }),
              }
            })
          }),
        )
      } else if current == "/" ||
        current == "/login" ||
        current.has_prefix("/spaces/") {
        data.view2(language, (data, language) => {
          match data {
            Pending => loading_view(language, false)
            Ready(data) => workspace_view(data, language)
            Unavailable(error) =>
              failure_view(language, error, refresh(Refresh))
          }
        })
      } else {
        language.view(language => {
          failure_view(
            language,
            "route",
            @nav.replace_url(main_space_url(user)),
          )
        })
      }
    },
    by=current => current,
  )
  data.view6(path, language, locale, session, content, (
    data,
    path,
    language,
    locale,
    session,
    content,
  ) => {
    let (space, documents) = match data {
      Ready(data) => (Some(data.space), data.documents)
      _ => (None, [])
    }
    div(class="app-shell", [
      sidebar(
        user,
        language,
        space,
        documents,
        document_id(path),
        document_id(path) is None,
        session.busy,
        emit(Logout),
      ),
      main_(class="main-panel", [
        workspace_header(space, document_id(path) is Some(_), language, locale),
        error_banner(language, session.error),
        content,
      ]),
    ])
  })
}

///|
fn workspace_header(
  space : Space?,
  reading : Bool,
  language : String,
  locale : @html.Html,
) -> @html.Html {
  header(class="workspace-topbar", [
    div(class="breadcrumbs", [
      a(href=space.map(s => "/spaces/\{encoded(s.id)}").unwrap_or("/"), [
        icon(if reading { "back" } else { "folder" }),
        span(
          space
          .map(s => s.name)
          .unwrap_or(@i18n.text(language, "navigation.workspace")),
        ),
      ]),
      if reading {
        span(class="breadcrumb-current", [
          icon("arrow"),
          text(@i18n.text(language, "navigation.document")),
        ])
      } else {
        nothing
      },
    ]),
    div(class="topbar-actions", [locale]),
  ])
}
