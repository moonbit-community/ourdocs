///|
fn workspace_view(
  data : SpaceData,
  folder : Folder?,
  language : String,
  create : @html.Html,
  management : DocumentManagement,
  emit : @rabbita.Emit[DocumentManagementMsg],
  folder_emit : @rabbita.Emit[FolderMsg],
  import_emit : @rabbita.Emit[ImportMsg],
  reordering : Bool,
  toggle_reordering : @rabbita.Cmd,
) -> @html.Html {
  let space = encoded(data.space.id)
  let index = data.folder_index()
  let parent = folder.map(folder => folder.id)
  let folders = index.children(parent)
  let documents = data.documents_in(parent)
  let has_folders = !index.folders.is_empty()
  let can_drop_here = parent is Some(_) || !folders.is_empty()
  let document_counts : Map[String, Int32] = Map([])
  for _, folder_id in index.locations {
    document_counts[folder_id] = document_counts.get(folder_id).unwrap_or(0) + 1
  }
  let rows : Map[String, @html.Html] = Map([])
  for doc in documents {
    rows[doc.id] = tr(
      attrs=Attrs::build()
        .data_set("sort-id", doc.id)
        .data_set("sort-title", doc.title),
      [
        td(
          class="document-grip-cell",
          document_grip(doc, language, management.busy, has_folders),
        ),
        td([
          a(
            class="document-title-link",
            href="/documents/" + encoded(doc.id),
            attrs=if has_folders {
              sortable_title(Attrs::build())
            } else {
              Attrs::build()
            },
            [
              span(class="file-icon", icon("document")),
              div([@html.strong(doc.title), p(doc.summary)]),
            ],
          ),
        ]),
        td(class="author-column", doc.author),
        td(
          class="date-column",
          short_date(doc.updated_at, @i18n.locale(language).tag),
        ),
        td(
          class="document-action-column",
          document_actions(
            doc,
            language,
            management.busy,
            emit,
            "workspace",
            file=if has_folders {
              Some(
                folder_emit.map(entry => {
                  OpenFolderForm(FileDocument(entry.0), entry.1)
                }),
              )
            } else {
              None
            },
          ),
        ),
      ],
    )
  }
  let folder_rows : Map[String, @html.Html] = Map([])
  for position, folder in folders {
    folder_rows[folder.id] = tr(
      attrs=Attrs::build()
        .data_set("folder-row", folder.id)
        .data_set("folder-drop-target", folder.id)
        .data_set("sort-id", folder.id)
        .data_set("sort-title", folder.name),
      [
        td(
          class="document-grip-cell",
          workspace_item_grip(
            @i18n.text(language, "folders.reorder", params={
              "name": folder.name,
            }),
            @i18n.text(language, "folders.dragHint"),
            management.busy,
          ),
        ),
        td([
          a(
            class="document-title-link",
            href=workspace_folder_path(space, Some(folder.id)),
            attrs=sortable_title(Attrs::build()),
            [span(class="file-icon", icon("folder")), @html.strong(folder.name)],
          ),
        ]),
        td(class="author-column", nothing),
        td(class="date-column", nothing),
        td(
          class="document-action-column",
          folder_actions(
            folder,
            space,
            language,
            "workspace",
            folder_emit,
            up=position > 0 && !management.busy,
            down=position + 1 < folders.length() && !management.busy,
            sort_documents=if !management.busy &&
              document_counts.get(folder.id).unwrap_or(0) > 1 {
              Some(emit(SortFolderDocuments(folder.id)))
            } else {
              None
            },
            creation=[
              import_menu_action(
                Some(folder.id),
                folder.name,
                "folder-actions-workspace-" + folder.id + "-trigger",
                language,
                import_emit,
              ),
            ],
          ),
        ),
      ],
    )
  }
  div(
    class=if folder is Some(_) {
      "workspace-content workspace-index folder-index"
    } else {
      "workspace-content workspace-index"
    },
    attrs=Attrs::build().data_set("document-drag-region", ""),
    [
      div(class="workspace-heading", [
        h1(folder.map(folder => folder.name).unwrap_or(data.space.name)),
        if folder is Some(_) || data.space.description.is_empty() {
          nothing
        } else {
          p(data.space.description)
        },
      ]),
      section(class="documents-section", [
        div(class="section-heading", [
          div(class="document-list-heading", [
            h2(
              @i18n.text(
                language,
                if has_folders {
                  "folders.contents"
                } else {
                  "documents.all"
                },
              ),
            ),
            span(
              class="document-count",
              @i18n.text(language, "documents.count", count=documents.length()),
            ),
          ]),
          div(class="document-list-actions", [
            if documents.length() > 1 && !can_drop_here {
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
            new_folder_button(parent, language, folder_emit),
            button(
              id="workspace-import-markdown",
              type_="button",
              class="text-button new-folder-button",
              attrs=Attrs::build()
                .aria_haspopup("dialog")
                .aria_controls(import_dialog_id),
              on_click=import_emit(
                OpenImport(
                  parent,
                  folder.map(folder => folder.name).unwrap_or(data.space.name),
                  "workspace-import-markdown",
                ),
              ),
              [icon("upload"), span(@i18n.text(language, "transfer.import"))],
            ),
            create,
          ]),
        ]),
        if documents.is_empty() && folders.is_empty() {
          div(class="empty-state", [
            icon(if parent is Some(_) { "folder" } else { "document" }),
            h2(
              @i18n.text(
                language,
                if parent is Some(_) {
                  "folders.empty"
                } else {
                  "documents.empty.title"
                },
              ),
            ),
            p(
              @i18n.text(
                language,
                if parent is Some(_) {
                  "folders.emptyHint"
                } else {
                  "documents.empty.description"
                },
              ),
            ),
          ])
        } else {
          table(
            class="document-table",
            attrs=Attrs::build()
              .id("workspace-documents")
              .data_set("folder-drag", can_drop_here.to_string())
              .attribute(
                "data-reordering",
                if reordering && documents.length() > 1 {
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
              if folders.is_empty() {
                nothing
              } else {
                tbody(
                  class="workspace-folder-rows",
                  attrs=Attrs::build()
                    .data_set("sort-scope", "folders")
                    .data_set("folder-parent", parent.unwrap_or(""))
                    .aria_busy(management.busy.to_string()),
                  folder_rows,
                )
              },
              tbody(
                attrs=Attrs::build()
                  .attribute("data-sort-scope", "documents")
                  .data_set("document-folder", parent.unwrap_or(""))
                  .aria_busy(management.busy.to_string()),
                rows,
              ),
            ],
          )
        },
      ]),
      p(class="workspace-footnote", [
        icon("lock"),
        span(@i18n.text(language, "documents.membersOnly")),
      ]),
    ],
  )
}
