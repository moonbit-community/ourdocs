///|
fn authenticated_component(
  user : User,
  session : @rabbita.Val[SessionState],
  emit : @rabbita.Emit[SessionMsg],
  path : @rabbita.Val[String],
  language : @rabbita.Val[String],
  locale : @rabbita.Val[@html.Html],
) -> @rabbita.Val[@html.Html] {
  let (_, apply_preferences) = account_preferences(user, emit)
  let (selected_space, set_space) = @rabbita.create_variable(
    encoded(user.main_space_id),
  )
  let space_key = path.map2(selected_space, (path, selected) => {
    if path.has_prefix("/spaces/") && path.length() > 8 && path != "/spaces/new" {
      path[8:].to_owned().split("/").next().unwrap_or("").to_owned()
    } else {
      selected
    }
  })
  space_key.switch_by(
    id => {
      workspace_component(
        id, user, session, emit, path, language, locale, set_space, apply_preferences,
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
  apply_preferences : @rabbita.Emit[AccountSettings],
) -> @rabbita.Val[@html.Html] {
  let (data, refresh) : (@rabbita.Val[LoadState[SpaceData]], _) = resource_component(
    "/api/spaces/\{id}/documents",
    emit(Expired),
    owner=user.id,
  )
  let newly_created : Ref[String?] = { val: None, }
  let controls = spaces_navigation(
    user,
    path.map(_ => id),
    language,
    session,
    emit(Logout),
    emit(Expired),
  )
  let metadata_changed = refresh.map((document : Document) => {
    Modify(data => {
      if encoded(document.space_id) != id {
        return data
      }
      let documents = data.documents.filter(doc => doc.id != document.id)
      let current = data.documents
        .iter()
        .find_first(doc => doc.id == document.id)
      let document = match current {
        Some(current) => {
          let title = if current.title_revision > document.title_revision {
            current
          } else {
            document
          }
          {
            ..title,
            updated_at: if current.updated_at > document.updated_at {
              current.updated_at
            } else {
              document.updated_at
            },
          }
        }
        None => document
      }
      documents.push(document)
      documents.sort_by((a, b) => {
        if a.updated_at == b.updated_at {
          a.id.compare(b.id)
        } else {
          b.updated_at.compare(a.updated_at)
        }
      })
      { ..data, documents, }
    })
  })
  let create = create_document_component(
    id,
    language,
    emit(Expired),
    @cmd.Emit(document => {
      let current = pathname()
      if document_id(current) is None &&
        (current == "/" || current == "/login" || current == "/spaces/\{id}") {
        newly_created.val = Some(document.id)
        @rabbita.batch([
          metadata_changed(document),
          @nav.push_url("/documents/\{encoded(document.id)}"),
        ])
      } else {
        metadata_changed(document)
      }
    }),
    user.id,
  )
  let content = path.switch_by(
    current => {
      if document_id(current) is Some(id) {
        let focus_new = newly_created.val == Some(id)
        if focus_new {
          newly_created.val = None
        }
        reader_component(
          id,
          language,
          emit(Expired),
          select_space,
          user.id,
          metadata_changed,
          focus_new,
          refresh.map(update => {
            Modify(data => {
              let (id, updated_at) = update
              {
                ..data,
                documents: data.documents.map(doc => {
                  if doc.id == id {
                    {
                      ..doc,
                      updated_at: if updated_at > doc.updated_at {
                        updated_at
                      } else {
                        doc.updated_at
                      },
                    }
                  } else {
                    doc
                  }
                }),
              }
            })
          }),
        )
      } else if current.has_prefix("/settings/") {
        personal_settings_component(
          user,
          current,
          language,
          apply_preferences,
          emit(Expired),
        )
      } else if current == "/spaces/new" {
        create_space_component(user, language, emit(Expired))
      } else if current == "/spaces/" + id + "/settings" {
        space_settings_component(
          user,
          id,
          language,
          emit(Expired),
          refresh.map(space => Modify(data => { ..data, space, })),
        )
      } else if current == "/spaces/" + id + "/members" {
        space_members_component(user, id, language, emit(Expired))
      } else if current.has_prefix("/invitations/") {
        invitation_component(
          user,
          current[13:].to_owned(),
          language,
          emit(Expired),
        )
      } else if current == "/" ||
        current == "/login" ||
        current.has_prefix("/spaces/") {
        data.view3(language, create, (data, language, create) => {
          match data {
            Pending => loading_view(language, false)
            Ready(data) => workspace_view(data, language, create)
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
  let sidebar_data = data.map2(controls, (data, controls) => (data, controls))
  sidebar_data.view6(path, language, locale, session, content, (
    data,
    path,
    language,
    locale,
    session,
    content,
  ) => {
    let (data, controls) = data
    let (space, documents) = match data {
      Ready(data) => (Some(data.space), data.documents)
      _ => (None, [])
    }
    div(class="app-shell", [
      sidebar(
        session.user.unwrap_or(user),
        language,
        space,
        documents,
        document_id(path),
        path == "/" || path == "/login" || path == "/spaces/" + id,
        session.busy,
        emit(Logout),
        controls,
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
