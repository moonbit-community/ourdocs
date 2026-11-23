///|
fn authenticated_component(
  user : User,
  session : @rabbita.Val[SessionState],
  emit : @rabbita.Emit[SessionMsg],
  route : @rabbita.Val[RouteLocation],
  language : @rabbita.Val[String],
  locale : @rabbita.Val[@html.Html],
  visit_notification : @rabbita.Emit[(String, String, @rabbita.Cmd)],
) -> @rabbita.Val[@html.Html] {
  let path = route.map(route => route.path)
  let (_, apply_preferences) = account_preferences(user, emit)
  let notifications = notifications_component(
    user,
    language,
    emit(Expired),
    visit_notification,
  )
  let (layout, layout_emit) = sidebar_layout_component(user.id)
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
        layout, layout_emit, route, notifications,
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
  layout : @rabbita.Val[SidebarLayout],
  layout_emit : @rabbita.Emit[SidebarMsg],
  route : @rabbita.Val[RouteLocation],
  notifications : @rabbita.Val[@html.Html],
) -> @rabbita.Val[@html.Html] {
  let (data, refresh) : (@rabbita.Val[LoadState[SpaceData]], _) = resource_component(
    "/api/spaces/\{id}/documents",
    emit(Expired),
    owner=user.id,
  )
  let (document_management, document_emit) = document_management_component(
    id,
    user.id,
    data,
    refresh,
    language,
    emit(Expired),
  )
  let (shared, refresh_shared) : (@rabbita.Val[LoadState[SharedDocuments]], _) = resource_component(
    "/api/shared-documents",
    emit(Expired),
    owner=user.id,
    cache=false,
  )
  let newly_created : Ref[String?] = { val: None, }
  let controls = spaces_navigation(
    user,
    path.map(_ => id),
    language,
    session,
    emit(Expired),
    load_trash=document_emit(LoadTrash),
  )
  let metadata_changed = refresh.map((document : Document) => {
    Modify(data => {
      if encoded(document.space_id) != id {
        return data
      }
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
      let documents = if current is Some(_) {
        data.documents.map(item => {
          if item.id == document.id {
            document
          } else {
            item
          }
        })
      } else {
        [document, ..data.documents]
      }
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
          refresh_shared(Refresh),
          route.map(route => {
            if document_id(route.path) == Some(id) {
              (route.fragment, route.activation)
            } else {
              ("", 0)
            }
          }),
        )
      } else if document_share_path(current) {
        claim_share_component(
          user.id,
          language,
          emit(Expired),
          refresh_shared(Refresh),
        )
      } else if current == "/spaces/" + id + "/trash" {
        document_management.view2(language, (state, language) => {
          document_trash_view(state, language, document_emit)
        })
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
        let (reordering, set_reordering) = @rabbita.create_variable(false)
        data.view5(language, create, document_management, reordering, (
          data,
          language,
          create,
          management,
          reordering,
        ) => {
          match data {
            Pending => loading_view(language, false)
            Ready(data) =>
              workspace_view(
                data,
                language,
                create,
                management,
                document_emit,
                reordering,
                set_reordering(order => !order),
              )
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
  let sidebar_data = data.map5(controls, document_management, layout, shared, (
    data,
    controls,
    management,
    layout,
    shared,
  ) => (data, controls, management, layout, shared))
  let account = account_menu_component(session, language, path, emit(Logout))
  let chrome = content.map3(account, notifications, (content, account, inbox) => {
    (content, account, inbox)
  })
  sidebar_data.view6(path, language, locale, session, chrome, (
    data,
    path,
    language,
    locale,
    session,
    chrome,
  ) => {
    let (data, controls, management, layout, shared) = data
    let (content, account, inbox) = chrome
    let (space, documents) = match data {
      Ready(data) => (Some(data.space), data.documents)
      _ => (None, [])
    }
    let shared = match shared {
      Ready(list) => list.documents
      _ => []
    }
    let shared_ids : Set[String] = Set(shared.map(doc => doc.id))
    let at_workspace = path == "/" ||
      path == "/login" ||
      path == "/spaces/" + id
    div(
      class="app-shell",
      attrs=Attrs::build()
        .data_set("sidebar-owner", user.id)
        .data_set("sidebar-collapsed", layout.collapsed.to_string())
        .style("--sidebar-min-width", "\{sidebar_min_width}px")
        .style("--sidebar-max-width", "\{sidebar_max_width}px")
        .style(
          "--sidebar-width",
          layout.width
          .map(width => "\{width}px")
          .unwrap_or("var(--sidebar-auto-width)"),
        ),
      [
        sidebar(
          language,
          space,
          documents.filter(doc => !shared_ids.contains(doc.id)),
          shared,
          document_id(path),
          at_workspace,
          controls,
          management,
          document_emit,
          layout,
          layout_emit,
        ),
        workspace_header(
          space,
          documents
          .iter()
          .concat(shared.iter())
          .find_first(doc => Some(encoded(doc.id)) == document_id(path))
          .map(doc => doc.title),
          at_workspace,
          language,
          locale,
          layout,
          layout_emit,
          account,
          inbox,
        ),
        main_(
          class="main-panel",
          attrs=Attrs::build().data_set("editor-scrollport", ""),
          [
            error_banner(language, session.error),
            document_management_feedback(management, language, document_emit),
            content,
          ],
        ),
      ],
    )
  })
}

///|
fn workspace_header(
  space : Space?,
  document_title : String?,
  at_workspace : Bool,
  language : String,
  locale : @html.Html,
  layout : SidebarLayout,
  layout_emit : @rabbita.Emit[SidebarMsg],
  account : @html.Html,
  inbox : @html.Html,
) -> @html.Html {
  header(
    class="workspace-topbar",
    attrs=Attrs::build().data_set("workspace-home", at_workspace.to_string()),
    [
      if layout.collapsed {
        button(
          type_="button",
          class="icon-button sidebar-expand",
          on_click=layout_emit(ToggleSidebar),
          attrs=Attrs::build()
            .aria_label(@i18n.text(language, "sidebar.expand"))
            .aria_controls("workspace-sidebar")
            .aria_expanded("false")
            .data_set("sidebar-toggle", "expand")
            .data_set("tooltip", @i18n.text(language, "sidebar.expand")),
          icon("sidebar-expand"),
        )
      } else {
        nothing
      },
      div(class="breadcrumbs", [
        a(href=space.map(s => "/spaces/\{encoded(s.id)}").unwrap_or("/"), [
          icon(if at_workspace { "folder" } else { "back" }),
          span(
            space
            .map(s => s.name)
            .unwrap_or(@i18n.text(language, "navigation.workspace")),
          ),
        ]),
        if document_title is Some(title) {
          span(class="breadcrumb-current", [
            icon("arrow"),
            span(
              attrs=Attrs::build()
                .data_set("breadcrumb-title", "")
                .data_set("tooltip", title),
              title,
            ),
          ])
        } else {
          nothing
        },
      ]),
      div(class="topbar-actions", [locale, inbox, account]),
    ],
  )
}
