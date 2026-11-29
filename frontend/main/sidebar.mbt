///|
fn sidebar(
  language : String,
  space : Space?,
  documents : Array[Document],
  folders : FolderIndex,
  shared : Array[Document],
  document_id : String?,
  current_folder : String?,
  at_workspace : Bool,
  controls : @html.Html,
  management : DocumentManagement,
  document_actions_emit : @rabbita.Emit[DocumentManagementMsg],
  folder_emit : @rabbita.Emit[FolderMsg],
  create : CreateModel,
  create_emit : @rabbita.Emit[CreateMsg],
  import_emit : @rabbita.Emit[ImportMsg],
  export_emit : @rabbita.Emit[ExportMsg],
  expanded : Map[String, Bool],
  expand : @rabbita.Emit[(String, Bool)],
  layout : SidebarLayout,
  layout_emit : @rabbita.Emit[SidebarMsg],
) -> @html.Html {
  let space_key = space.map(s => encoded(s.id)).unwrap_or("")
  let space_path = if space is Some(_) {
    workspace_folder_path(space_key, None)
  } else {
    "/"
  }
  let trail = Set::from_array(
    folders.trail(current_folder).map(folder => folder.id),
  )
  let document_groups : Map[String, Array[Document]] = Map([])
  let folder_groups : Map[String, Array[Folder]] = Map([])
  for doc in documents {
    let parent = folders.locations.get(doc.id).unwrap_or("")
    let siblings = document_groups.get(parent).unwrap_or([])
    siblings.push(doc)
    document_groups[parent] = siblings
  }
  for folder in folders.folders {
    let parent = folder.parent_id.unwrap_or("")
    let siblings = folder_groups.get(parent).unwrap_or([])
    siblings.push(folder)
    folder_groups[parent] = siblings
  }
  let file : @rabbita.Emit[(Document, String)]? = if folders.folders.is_empty() {
    None
  } else {
    Some(
      folder_emit.map(entry => OpenFolderForm(FileDocument(entry.0), entry.1)),
    )
  }
  fn contents(parent : String, depth : Int32) -> @html.Html {
    let indent = "\{depth.min(5) * 12}px"
    let documents = document_groups.get(parent).unwrap_or([])
    let rows : Map[String, @html.Html] = Map([])
    for index, doc in documents {
      let active = document_id == Some(encoded(doc.id))
      rows[doc.id] = div(
        class="sidebar-document-row",
        attrs=Attrs::build()
          .data_set("sort-id", doc.id)
          .data_set("sort-title", doc.title),
        [
          a(
            class=if active {
              "nav-link document-link selected"
            } else {
              "nav-link document-link"
            },
            href="/documents/" + encoded(doc.id),
            attrs=sortable_title(
              Attrs::build()
              .data_set("tooltip", doc.title)
              .aria_current(if active { "page" } else { "false" }),
            ),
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
            file~,
            export_emit~,
          ),
        ],
      )
    }
    let branches : Map[String, @html.Html] = Map([])
    let siblings = folder_groups.get(parent).unwrap_or([])
    for position, folder in siblings {
      let open = expanded.get(folder.id).unwrap_or(trail.contains(folder.id))
      let active = document_id is None && current_folder == Some(folder.id)
      let group_id = "sidebar-children-" + folder.id
      let toggle = expand((folder.id, !open))
      let toggle_label = @i18n.text(
        language,
        if open {
          "folders.collapse"
        } else {
          "folders.expand"
        },
        params={ "name": folder.name },
      )
      let link_attrs = Attrs::build()
        .aria_current(if active { "page" } else { "false" })
        .data_set("tooltip", if active { toggle_label } else { folder.name })
        .on_click(event => {
          guard active &&
            event.get_button() == 0 &&
            !(event.get_meta_key() ||
            event.get_ctrl_key() ||
            event.get_shift_key() ||
            event.get_alt_key()) else {
            return @rabbita.none
          }
          // Rabbita also installs its own navigation listener on the link.
          event.prevent_default()
          event.stop_immediate_propagation()
          toggle
        })
      let link_attrs = if active {
        link_attrs.aria_controls(group_id).aria_expanded(open.to_string())
      } else {
        link_attrs
      }
      branches[folder.id] = div(
        class="sidebar-folder-branch",
        attrs=Attrs::build()
          .data_set("sort-id", folder.id)
          .data_set("sort-title", folder.name),
        [
          div(
            class="sidebar-folder-row",
            style=["--folder-indent:" + indent],
            attrs=Attrs::build()
              .data_set("sidebar-folder", folder.id)
              .data_set("folder-closed", (!open).to_string())
              .data_set("folder-drop-target", folder.id),
            [
              button(
                type_="button",
                class="sidebar-folder-disclosure",
                on_click=toggle,
                attrs=Attrs::build()
                  .aria_controls(group_id)
                  .aria_expanded(open.to_string())
                  .aria_label(toggle_label)
                  .data_set("tooltip", toggle_label),
                icon(if open { "folder-open" } else { "folder" }),
              ),
              a(
                class=if active {
                  "nav-link sidebar-folder-link selected"
                } else {
                  "nav-link sidebar-folder-link"
                },
                href=workspace_folder_path(space_key, Some(folder.id)),
                attrs=sortable_title(link_attrs),
                span(folder.name),
              ),
              folder_actions(
                folder,
                space_key,
                language,
                "sidebar",
                folder_emit,
                up=position > 0 && !management.busy,
                down=position + 1 < siblings.length() && !management.busy,
                creation=sidebar_create_actions(
                  Some(folder.id),
                  folder.name,
                  "folder-actions-sidebar-" + folder.id + "-trigger",
                  language,
                  management.busy,
                  create,
                  create_emit,
                  folder_emit,
                  import_emit,
                ),
              ),
            ],
          ),
          div(
            id=group_id,
            class="sidebar-folder-children",
            hidden=!open,
            if open {
              contents(folder.id, depth + 1)
            } else {
              nothing
            },
          ),
        ],
      )
    }
    @html.fragment([
      div(
        class="sidebar-folders",
        style=["--folder-indent:" + indent],
        attrs=Attrs::build()
          .data_set("sort-scope", "folders")
          .data_set("folder-parent", parent)
          .aria_busy(management.busy.to_string()),
        branches,
      ),
      div(
        class="sidebar-documents",
        style=["--folder-indent:" + indent],
        attrs=Attrs::build()
          .attribute("data-sort-scope", "documents")
          .data_set("document-folder", parent)
          .aria_busy(management.busy.to_string()),
        rows,
      ),
    ])
  }
  let attrs = Attrs::build()
    .id("workspace-sidebar")
    .aria_label(@i18n.text(language, "navigation.label"))
  let hidden = layout.collapsed && !layout.compact
  let navigation_id = "workspace-sidebar-navigation"
  let navigation_trigger = navigation_id + "-trigger"
  let navigation_label = @i18n.text(language, "navigation.label")
  let navigation = nav(
    attrs=Attrs::build()
      .aria_label(navigation_label)
      .data_set("document-drag-region", ""),
    [
      a(
        class=if at_workspace { "nav-link selected" } else { "nav-link" },
        href=space_path,
        attrs=if space is Some(_) {
          Attrs::build().data_set("folder-drop-target", "")
        } else {
          Attrs::build()
        },
        [icon("home"), span(@i18n.text(language, "documents.all"))],
      ),
      div(class="sidebar-tree-heading", [
        p(class="nav-caption", @i18n.text(language, "navigation.documents")),
        if space is Some(_) {
          let id = "sidebar-create"
          let label = @i18n.text(language, "sidebar.create")
          workspace_actions_menu(
            id,
            label,
            label,
            sidebar_create_actions(
              None,
              space.map(space => space.name).unwrap_or(""),
              id + "-trigger",
              language,
              management.busy,
              create,
              create_emit,
              folder_emit,
              import_emit,
            ),
            trigger_icon="plus",
            trigger_class="icon-button sidebar-create-trigger",
          )
        } else {
          nothing
        },
      ]),
      contents("", 0),
      if shared.is_empty() {
        nothing
      } else {
        div(
          class="shared-documents",
          attrs=Attrs::build().data_set("shared-documents", ""),
          [
            p(class="nav-caption", @i18n.text(language, "share.sharedWithMe")),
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
  )
  aside(
    class="sidebar",
    hidden~,
    attrs=if hidden { attrs.attribute("inert", "") } else { attrs },
    [
      div(class="sidebar-heading", [
        brand(),
        if layout.compact {
          button(
            type_="button",
            id=navigation_trigger,
            class="icon-button sidebar-navigation-trigger",
            attrs=Attrs::build()
              .aria_label(navigation_label)
              .aria_controls(navigation_id)
              .aria_haspopup("dialog"),
            on_click=@modal.show(navigation_id, opener=navigation_trigger),
            icon("sidebar-expand"),
          )
        } else {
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
          )
        },
      ]),
      if layout.compact {
        @modal.view(
          navigation_id,
          class="sidebar-sheet mobile-sheet",
          attrs=Attrs::build().aria_label(navigation_label),
          light_dismiss=true,
          fallback_focus=navigation_trigger,
          [
            @html.header(class="sidebar-sheet-header", [
              @html.h2(navigation_label),
              button(
                type_="button",
                class="icon-button",
                attrs=Attrs::build()
                  .autofocus(true)
                  .aria_label(@i18n.text(language, "navigation.close")),
                on_click=@modal.close(navigation_id),
                icon("close"),
              ),
            ]),
            navigation,
          ],
        )
      } else {
        navigation
      },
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
          .data_set("sidebar-resize", "")
          .data_set("tooltip", @i18n.text(language, "sidebar.resizeHint")),
        nothing,
      ),
    ],
  )
}
