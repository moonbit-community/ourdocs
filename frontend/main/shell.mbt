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
  let (layout, layout_emit) = sidebar_layout_component(user.id)
  let notifications = notifications_component(
    user,
    language,
    layout.map(layout => layout.compact),
    emit(Expired),
    visit_notification,
  )
  let closed_panel : DocumentPanel? = None
  let (current_panel, set_panel) = @rabbita.create_variable(closed_panel)
  let panel_memory : DocumentPanelMemory = {
    current: current_panel,
    remember: set_panel.map(panel => _ => panel),
  }
  let join_invitation : Ref[SpaceJoinInvitation?] = { val: None, }
  let remembered = last_opened_space(user.id)
  let (selected_space, set_space) = @rabbita.create_variable(
    encoded(
      if ["", ".", "..", "new"].contains(remembered) {
        user.main_space_id
      } else {
        remembered
      },
    ),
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
        layout, layout_emit, route, notifications, join_invitation, panel_memory,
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
  join_invitation : Ref[SpaceJoinInvitation?],
  panel_memory : DocumentPanelMemory,
) -> @rabbita.Val[@html.Html] {
  let opened : Ref[Bool] = { val: false, }
  let (data, refresh) : (@rabbita.Val[LoadState[SpaceData]], _) = resource_component(
    "/api/spaces/\{id}/documents",
    emit(Expired),
    owner=user.id,
    loaded=data => {
      guard !opened.val else { return @rabbita.none }
      opened.val = true
      let space = data.space.id
      remember_opened_space(user.id, space)
      select_space(_ => encoded(space))
    },
  )
  let (document_management, document_emit) = document_management_component(
    id,
    user.id,
    data,
    refresh,
    language,
    emit(Expired),
  )
  let initial_expansion : Map[String, Bool] = Map([])
  let (expanded_folders, set_expanded) = @rabbita.create_variable(
    initial_expansion,
  )
  let expand = set_expanded.map((entry : (String, Bool)) => {
    folders => {
      let (id, open) = entry
      let folders = folders.copy()
      folders[id] = open
      folders
    }
  })
  let (folder_dialog, folder_emit, folder_busy) = folders_component(
    id,
    user.id,
    data,
    language,
    emit(Expired),
    document_emit,
    expand,
  )
  let document_management = document_management.map2(folder_busy, (
    management,
    busy,
  ) => { ..management, busy: management.busy || busy, })
  let (shared, refresh_shared) : (@rabbita.Val[LoadState[SharedDocuments]], _) = resource_component(
    "/api/shared-documents",
    emit(Expired),
    owner=user.id,
    cache=false,
  )
  let breadcrumb_data = data.map4(shared, path, language, (
    data,
    shared,
    path,
    language,
  ) => workspace_breadcrumb_data(id, data, shared, path, language))
  let breadcrumbs = workspace_breadcrumbs_component(breadcrumb_data)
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
  let created : @cmd.Emit[((Document, String?, Bool), Bool)] = @cmd.Emit(entry => {
    let (result, focus_new) = entry
    let (document, parent, open) = result
    let update = document_emit(
      UpdateSpaceStructure(data => {
        if encoded(document.space_id) != id {
          return data
        }
        let documents = if data.documents
          .iter()
          .any(doc => doc.id == document.id) {
          data.documents
        } else {
          [document, ..data.documents]
        }
        {
          ..data,
          documents,
          structure: Some(data.folder_index().file(document.id, parent)),
        }
      }),
    )
    let reveal = match parent {
      Some(parent) => expand((parent, true))
      None => @rabbita.none
    }
    if open {
      if focus_new {
        newly_created.val = Some(document.id)
      }
      @rabbita.batch([
        update,
        reveal,
        @nav.push_url("/documents/\{encoded(document.id)}"),
      ])
    } else {
      @rabbita.batch([update, reveal])
    }
  })
  let (create, create_emit) = create_document_component(
    id,
    language,
    emit(Expired),
    created.map(result => (result, true)),
    user.id,
  )
  let (import_dialog, import_emit) = document_import_component(
    id,
    user.id,
    language,
    emit(Expired),
    created.map(result => (result, false)),
  )
  let (export_state, export_emit) = document_export_component(
    user.id,
    emit(Expired),
  )
  let page = path.switch_by(
    current => {
      if document_id(current) is Some(id) {
        let focus_new = newly_created.val == Some(id)
        if focus_new {
          newly_created.val = None
        }
        return reader_component(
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
          join_invitation,
          export_emit,
          panel_memory,
        )
      }
      let content = if document_share_path(current) {
        claim_share_component(
          user.id,
          language,
          emit(Expired),
          refresh_shared(Refresh),
          join_invitation,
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
          emit.map(username => UsernameChanged(username)),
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
      } else if current == "/" {
        data.switch_by(
          state => {
            match state {
              Ready(_) =>
                workspace_home_redirect(
                  workspace_folder_path(id, None),
                  language,
                )
              Unavailable("missing") if id != encoded(user.main_space_id) =>
                workspace_home_redirect(main_space_url(user), language)
              Unavailable(error) =>
                language.view(language => {
                  failure_view(language, error, refresh(Refresh))
                })
              Pending =>
                language.view(language => loading_view(language, false))
            }
          },
          by=state => {
            match state {
              Ready(_) => "ready"
              Pending => "pending"
              Unavailable(error) => error
            }
          },
        )
      } else if current == "/login" || current.has_prefix("/spaces/") {
        let (reordering, set_reordering) = @rabbita.create_variable(false)
        let folder_id = workspace_folder_id(current, id)
        let folder_route = current.has_prefix("/spaces/" + id + "/folders/")
        data.view5(language, create, document_management, reordering, (
          data,
          language,
          create,
          management,
          reordering,
        ) => {
          match data {
            Pending => loading_view(language, false)
            Ready(data) => {
              let folder = folder_id.bind(id => data.folder_index().find(id))
              if folder_route && folder is None {
                return failure_view(language, "missing", refresh(Refresh))
              }
              workspace_view(
                data,
                folder,
                language,
                create_document_view(create, language, folder_id, create_emit),
                management,
                document_emit,
                folder_emit,
                import_emit,
                reordering,
                set_reordering(order => !order),
              )
            }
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
      content.map(html => workspace_page(html))
    },
    by=current => current,
  )
  let pending_document = page.map(page => page.pending_export)
  let export_dialog = export_state.view3(language, pending_document, (
    state,
    language,
    pending_document,
  ) => {
    let pending = state is Some(draft) &&
      pending_document == Some(draft.document)
    export_dialog(state, language, pending, export_emit)
  })
  let sidebar_data = data.map7(
    controls,
    document_management,
    layout,
    shared,
    expanded_folders,
    create,
    (data, controls, management, layout, shared, expanded, create) => {
      (data, controls, management, layout, shared, expanded, create)
    },
  )
  let account = account_menu_component(session, language, path, emit(Logout))
  let page_layout = page.map2(panel_memory.current, (page, current_panel) => {
    (page, current_panel is Some(_))
  })
  let chrome = page_layout.map7(
    account,
    notifications,
    folder_dialog,
    import_dialog,
    export_dialog,
    breadcrumbs,
    (page, account, inbox, dialog, import_dialog, export_dialog, breadcrumbs) => {
      (page, account, inbox, dialog, import_dialog, export_dialog, breadcrumbs)
    },
  )
  sidebar_data.view6(path, language, locale, session, chrome, (
    data,
    path,
    language,
    locale,
    session,
    chrome,
  ) => {
    let (data, controls, management, layout, shared, expanded, create) = data
    let (
      (page, panel_remembered),
      account,
      inbox,
      dialog,
      import_dialog,
      export_dialog,
      breadcrumbs,
    ) = chrome
    let (space, documents, folder_index) = match data {
      Ready(data) => (Some(data.space), data.documents, data.folder_index())
      _ => (None, [], empty_folder_index)
    }
    let space_document_ids : Set[String] = Set(documents.map(doc => doc.id))
    let shared = match shared {
      Ready(list) =>
        list.documents.filter(doc => !space_document_ids.contains(doc.id))
      _ => []
    }
    let active_document = documents
      .iter()
      .concat(shared.iter())
      .find_first(doc => Some(encoded(doc.id)) == document_id(path))
    let current_folder = match active_document {
      Some(doc) => folder_index.locations.get(doc.id)
      None => workspace_folder_id(path, id)
    }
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
          documents,
          folder_index,
          shared,
          document_id(path),
          current_folder,
          at_workspace,
          controls,
          management,
          document_emit,
          folder_emit,
          create,
          create_emit,
          import_emit,
          export_emit,
          expanded,
          expand,
          layout,
          layout_emit,
        ),
        workspace_header(
          breadcrumbs,
          language,
          at_workspace,
          locale,
          layout,
          layout_emit,
          account,
          inbox,
          page.document_tools,
          page.show_document_breadcrumb,
        ),
        main_(
          class="main-panel",
          attrs=Attrs::build()
            .id("workspace-main")
            .tabindex(-1)
            .data_set("editor-scrollport", "")
            .data_set(
              "document-panel-retained",
              (page.document_panel_available && panel_remembered).to_string(),
            ),
          [
            error_banner(language, session.error),
            document_management_feedback(management, language, document_emit),
            page.content,
            dialog,
            import_dialog,
            export_dialog,
          ],
        ),
      ],
    )
  })
}

///|
fn workspace_home_redirect(
  url : String,
  language : @rabbita.Val[String],
) -> @rabbita.Val[@html.Html] {
  let (redirect, _) = @rabbita.create_state_with_init(
    init=_ => ((), @nav.replace_url(url)),
    update=(state, _ : Unit, _) => (state, @rabbita.none),
  )
  redirect.view2(language, (_, language) => loading_view(language, false))
}

///|
fn workspace_header(
  breadcrumbs : @html.Html,
  language : String,
  at_workspace : Bool,
  locale : @html.Html,
  layout : SidebarLayout,
  layout_emit : @rabbita.Emit[SidebarMsg],
  account : @html.Html,
  inbox : @html.Html,
  document_tools : @html.Html,
  show_document_breadcrumb : Bool,
) -> @html.Html {
  header(
    class="workspace-topbar",
    attrs=Attrs::build()
      .data_set("workspace-home", at_workspace.to_string())
      .data_set(
        "show-document-breadcrumb",
        show_document_breadcrumb.to_string(),
      ),
    [
      if layout.collapsed && !layout.compact {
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
      breadcrumbs,
      div(class="topbar-actions", [document_tools, locale, inbox, account]),
    ],
  )
}
