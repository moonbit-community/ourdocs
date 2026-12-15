///|
fn new_folder_button(
  parent : String?,
  language : String,
  emit : @rabbita.Emit[FolderMsg],
) -> @html.Html {
  button(
    id="new-workspace-folder",
    type_="button",
    class="text-button new-folder-button",
    on_click=emit(
      OpenFolderForm(AddFolder(parent, reveal=false), "new-workspace-folder"),
    ),
    [icon("folder-plus"), span(@i18n.text(language, "folders.new"))],
  )
}

///|
fn sidebar_create_actions(
  parent : String?,
  destination : String,
  trigger : String,
  language : String,
  busy : Bool,
  create : CreateModel,
  create_emit : @rabbita.Emit[CreateMsg],
  folder_emit : @rabbita.Emit[FolderMsg],
  import_emit : @rabbita.Emit[ImportMsg],
) -> Array[@html.Html] {
  [
    button(
      type_="button",
      class="document-action-item",
      disabled=busy || create.busy,
      on_click=create_emit(
        Create(@i18n.text(language, "documents.untitled"), parent, sidebar=true),
      ),
      [icon("document"), span(create_document_label(create, language, parent))],
    ),
    button(
      type_="button",
      class="document-action-item",
      disabled=busy,
      on_click=folder_emit(
        OpenFolderForm(AddFolder(parent, reveal=true), trigger),
      ),
      [icon("folder-plus"), span(@i18n.text(language, "folders.new"))],
    ),
    import_menu_action(parent, destination, trigger, language, import_emit),
  ]
}

///|
fn folder_actions(
  folder : Folder,
  space : String,
  language : String,
  location : String,
  emit : @rabbita.Emit[FolderMsg],
  up~ : Bool,
  down~ : Bool,
  sort_documents~ : @rabbita.Cmd?,
  creation~ : Array[@html.Html] = [],
) -> @html.Html {
  let id = "folder-actions-" + location + "-" + folder.id
  let trigger = id + "-trigger"
  workspace_item_actions(
    id,
    folder.name,
    language,
    [
      ..creation,
      a(
        class="document-action-item",
        href=workspace_folder_path(space, Some(folder.id)),
        [icon("folder"), span(@i18n.text(language, "folders.open"))],
      ),
      workspace_order_action("up", up, language),
      workspace_order_action("down", down, language),
      button(
        type_="button",
        class="document-action-item",
        disabled=sort_documents is None,
        on_click=sort_documents.unwrap_or(@rabbita.none),
        [
          icon("sort-ascending"),
          span(@i18n.text(language, "folders.sortDocumentsByName")),
        ],
      ),
      button(
        type_="button",
        class="document-action-item",
        on_click=emit(OpenFolderForm(RenameFolderItem(folder), trigger)),
        [icon("pencil"), span(@i18n.text(language, "folders.rename"))],
      ),
      button(
        type_="button",
        class="document-action-item",
        on_click=emit(OpenFolderForm(RelocateFolder(folder), trigger)),
        [icon("folder"), span(@i18n.text(language, "folders.move"))],
      ),
      button(
        type_="button",
        class="document-action-item danger",
        on_click=emit(OpenFolderForm(DeleteFolderItem(folder), trigger)),
        [icon("trash"), span(@i18n.text(language, "folders.delete"))],
      ),
    ],
  )
}

///|
fn folder_dialog_view(
  state : FolderForm,
  index : FolderIndex,
  language : String,
  emit : @rabbita.Emit[FolderMsg],
) -> @html.Html {
  let contents : Array[@html.Html] = if state.action is Some(action) {
    let (heading, confirm) = match action {
      AddFolder(_, ..) => ("folders.new", "folders.create")
      RenameFolderItem(_) => ("folders.rename", "folders.save")
      RelocateFolder(_) => ("folders.move", "folders.moveHere")
      FileDocument(_) => ("folders.moveDocument", "folders.moveHere")
      DeleteFolderItem(_) => ("folders.delete", "folders.delete")
    }
    let field = match action {
      AddFolder(_, ..) | RenameFolderItem(_) =>
        div(class="folder-field", [
          label(for_="folder-name", @i18n.text(language, "folders.name")),
          @text_field.view(
            state.name,
            emit.map(name => FolderName(name)),
            size=@text_field.Standard,
            id="folder-name",
            input_type=Text,
            name="name",
            maxlength=200,
            required=true,
            autofocus=true,
            read_only=state.busy,
          ),
        ])
      RelocateFolder(_) | FileDocument(_) =>
        @select.view(
          "folder-destination",
          @i18n.text(language, "folders.destination"),
          state.destination.unwrap_or("/"),
          folder_destinations(
            index,
            action,
            @i18n.text(language, "folders.root"),
          ),
          emit.map(id => FolderDestination(id)),
          attrs=Attrs::build().autofocus(true),
          disabled=state.busy,
          prefix=icon("folder"),
        )
      DeleteFolderItem(folder) =>
        p(
          id="folder-delete-message",
          @i18n.text(language, "folders.confirmDelete", params={
            "name": folder.name,
          }),
        )
    }
    let item = match action {
      FileDocument(document) => document.title
      RelocateFolder(folder) => folder.name
      _ => ""
    }
    [
      h2(id="workspace-folder-heading", @i18n.text(language, heading)),
      form(
        method_="post",
        attrs=Attrs::build()
          .aria_labelledby("workspace-folder-heading")
          .on_submit(event => {
            event.prevent_default()
            emit(SubmitFolderForm(folder_name_value()))
          }),
        [
          if item.is_empty() {
            nothing
          } else {
            p(class="folder-form-item", item)
          },
          field,
          if state.error.is_empty() {
            nothing
          } else {
            p(
              class="folder-form-error",
              attrs=Attrs::build().role("alert"),
              @i18n.text(language, "error." + state.error),
            )
          },
          div(class="ui-modal-actions", [
            button(
              type_="button",
              class="text-button",
              disabled=state.busy,
              attrs=Attrs::build().autofocus(action is DeleteFolderItem(_)),
              on_click=emit(CloseFolderForm),
              @i18n.text(language, "action.cancel"),
            ),
            button(
              type_="submit",
              class=if action is DeleteFolderItem(_) {
                "folder-delete-button"
              } else {
                "primary-button"
              },
              disabled=state.busy ||
                (
                  (action is RelocateFolder(_) || action is FileDocument(_)) &&
                  !folder_ready(state, action, index)
                ),
              @i18n.text(
                language,
                if state.busy {
                  "folders.saving"
                } else {
                  confirm
                },
              ),
            ),
          ]),
        ],
      ),
    ]
  } else {
    []
  }
  let attrs = Attrs::build().aria_labelledby("workspace-folder-heading")
  @modal.view(
    folder_dialog_id,
    class="folder-dialog",
    attrs=if state.action is Some(DeleteFolderItem(_)) {
      attrs.aria_describedby("folder-delete-message")
    } else {
      attrs
    },
    on_close=emit(CloseFolderForm),
    dismissible=!state.busy,
    fallback_focus="workspace-main",
    contents,
  )
}
