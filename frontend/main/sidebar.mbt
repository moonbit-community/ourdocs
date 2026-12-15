///|
fn sidebar(
  language : String,
  space : Space?,
  documents : Array[Document],
  folders : FolderIndex,
  shared : Array[Document],
  open_documents : Array[Document],
  open_state : OpenDocumentState,
  navigation_ready : Bool,
  close_document : @rabbita.Emit[OpenDocumentMsg],
  reveal_document : @rabbita.Emit[Document],
  document_id : String?,
  current_folder : String?,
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
  search_emit : @rabbita.Emit[SearchMsg],
) -> @html.Html {
  let space_key = space.map(s => encoded(s.id)).unwrap_or("")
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
                sort_documents=if !management.busy &&
                  document_groups.get(folder.id).unwrap_or([]).length() > 1 {
                  Some(document_actions_emit(SortFolderDocuments(folder.id)))
                } else {
                  None
                },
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
  let tree = nav(
    class="sidebar-space-navigation",
    attrs=Attrs::build().aria_label(navigation_label),
    [
      div(
        class="sidebar-section-heading sidebar-tree-heading",
        attrs=if space is Some(_) {
          Attrs::build()
          .data_set("document-drag-region", "")
          .data_set("folder-drop-target", "")
          .tabindex(-1)
        } else {
          Attrs::build()
        },
        [
          @html.h2(class="nav-caption", @i18n.text(language, "documents.all")),
          if space is Some(space) {
            let id = "sidebar-create"
            let label = @i18n.text(language, "sidebar.create")
            div(class="sidebar-tree-actions", [
              search_trigger(space, language, search_emit),
              workspace_actions_menu(
                id,
                label,
                label,
                sidebar_create_actions(
                  None,
                  space.name,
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
              ),
            ])
          } else {
            nothing
          },
        ],
      ),
      div(
        class="sidebar-tree",
        attrs=Attrs::build().data_set("document-drag-region", ""),
        [
          contents("", 0),
          if shared.is_empty() {
            nothing
          } else {
            div(
              class="shared-documents",
              attrs=Attrs::build().data_set("shared-documents", ""),
              [
                div(class="sidebar-section-heading", [
                  @html.h2(
                    class="nav-caption",
                    @i18n.text(language, "share.sharedWithMe"),
                  ),
                ]),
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
    ],
  )
  let navigation = div(
    class="sidebar-navigation",
    attrs=if navigation_ready {
      Attrs::build()
    } else {
      Attrs::build().aria_busy("true").attribute("inert", "")
    },
    [
      open_documents_view(
        open_documents, open_state, document_id, language, close_document, reveal_document,
      ),
      tree,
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
        @modal.bottom_sheet(
          navigation_id,
          class="sidebar-sheet",
          attrs=Attrs::build().aria_label(navigation_label),
          fallback_focus=navigation_trigger,
          [
            @html.header(class="ui-bottom-sheet-header", [
              @html.h2(navigation_label),
              button(
                type_="button",
                class="icon-button ui-bottom-sheet-dismiss",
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
      div(class="sidebar-bottom", controls),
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

///|
extern "js" fn reveal_sidebar_document(id : String) -> Unit =
  #|(id) => requestAnimationFrame(() => {
  #|  const tree = document.querySelector('.sidebar-tree');
  #|  const link = [...(tree?.querySelectorAll('a.document-link') ?? [])]
  #|    .find(link => link.getAttribute('href') === '/documents/' + id && link.getClientRects().length);
  #|  if (!link) return;
  #|  link.scrollIntoView({block: 'nearest', inline: 'nearest'});
  #|  link.focus({preventScroll: true});
  #|})

///|
fn open_documents_view(
  documents : Array[Document],
  state : OpenDocumentState,
  active : String?,
  language : String,
  emit : @rabbita.Emit[OpenDocumentMsg],
  reveal : @rabbita.Emit[Document],
) -> @html.Html {
  guard !documents.is_empty() || !state.history.is_empty() else {
    return nothing
  }
  fn rows(pinned : Bool) -> Map[String, @html.Html] {
    let rows = Map([])
    for doc in documents {
      let id = encoded(doc.id)
      guard state.is_pinned(id) == pinned else { continue }
      let selected = active == Some(id)
      let link_attrs = Attrs::build()
        .aria_current(if selected { "page" } else { "false" })
        .data_set("tooltip", doc.title)
      let row_attrs = Attrs::build().data_set("open-document", id)
      let row_attrs = if pinned {
        row_attrs.data_set("sort-id", id).data_set("sort-title", doc.title)
      } else {
        row_attrs
      }
      rows[id] = @html.li(class="sidebar-open-document", attrs=row_attrs, [
        a(
          class=if selected {
            "nav-link sidebar-open-link selected"
          } else {
            "nav-link sidebar-open-link"
          },
          href="/documents/" + id,
          attrs=if pinned && state.pinned.length() > 1 {
            sortable_title(link_attrs)
          } else {
            link_attrs
          },
          [icon("document"), span(doc.title)],
        ),
        workspace_item_actions(
          "sidebar-open-action-" + id,
          doc.title,
          language,
          [
            button(
              type_="button",
              class="document-action-item",
              attrs=Attrs::build().disabled(state.pins_busy),
              on_click=emit(TogglePinned(id)),
              [
                icon("pin"),
                span(
                  @i18n.text(
                    language,
                    if pinned {
                      "navigation.unpinDocument"
                    } else {
                      "navigation.pinDocument"
                    },
                  ),
                ),
              ],
            ),
            button(
              type_="button",
              class="document-action-item",
              on_click=reveal(doc),
              [
                icon("folder-open"),
                span(@i18n.text(language, "navigation.revealDocument")),
              ],
            ),
            if state.recent.contains(id) {
              button(
                type_="button",
                class="document-action-item",
                on_click=emit(CloseDocument(id)),
                [
                  icon("close"),
                  span(@i18n.text(language, "navigation.closeDocumentAction")),
                ],
              )
            } else {
              nothing
            },
          ],
          alternate_icon=if pinned { Some("pin") } else { None },
        ),
      ])
    }
    rows
  }
  let history_label = @i18n.text(language, "navigation.recentlyOpened")
  div(class="sidebar-open-documents", [
    div(class="sidebar-section-heading sidebar-open-heading", [
      @html.h2(
        class="nav-caption",
        @i18n.text(language, "navigation.quickAccess"),
      ),
      workspace_actions_menu(
        "sidebar-open-history",
        history_label,
        history_label,
        if state.history.is_empty() {
          [
            p(
              class="sidebar-recent-empty",
              @i18n.text(language, "navigation.recentlyOpenedEmpty"),
            ),
          ]
        } else {
          state.history.map(item => {
            a(
              class="document-action-item",
              href="/documents/" + encoded(item.id),
              [icon("document"), span(item.title)],
            )
          })
        },
        trigger_icon="history",
        trigger_class="icon-button sidebar-history-trigger",
        on_trigger=emit(RefreshRecentDocuments),
      ),
    ]),
    div(class="sidebar-open-document-lists", [
      if state.pinned.is_empty() {
        nothing
      } else {
        @html.ul(
          attrs=Attrs::build()
            .data_set("sort-scope", "pinned-documents")
            .aria_busy(state.pins_busy.to_string())
            .aria_label(@i18n.text(language, "navigation.pinnedDocuments")),
          rows(true),
        )
      },
      @html.ul(
        attrs=Attrs::build().aria_label(
          @i18n.text(language, "navigation.openDocuments"),
        ),
        rows(false),
      ),
    ]),
    div(
      class="sidebar-open-list-exits",
      attrs=Attrs::build().aria_hidden("true").attribute("inert", ""),
      nothing,
    ),
  ])
}
