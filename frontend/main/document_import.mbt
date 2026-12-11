///|
let import_dialog_id = "document-import-dialog"

///|
let import_file_id = "document-import-file"

///|
#derive(Eq, FromJson)
struct ImportPreview {
  title : String
  preview : String
  truncated : Bool
  image_count : Int32
  digest : String
  warnings : Array[TransferWarning]
}

///|
#derive(Eq)
struct ImportDraft {
  folder : String?
  destination : String
  title : String
  preview : ImportPreview?
  busy : Bool
  request_id : String
  error : String
}

///|
enum ImportMsg {
  OpenImport(String?, String, String)
  CloseImport
  ChangeImportFile
  EditImportTitle(String)
  SubmitImport
  PreviewedImport(Response)
  FinishedImport(String, String, Response)
}

///|
fn document_import_component(
  space : String,
  owner : String,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
  created : @rabbita.Emit[(Document, String?, Bool)],
) -> (@rabbita.Val[@html.Html], @rabbita.Emit[ImportMsg]) {
  let endpoint = "/api/spaces/\{space}/import"
  let (state, emit) = @rabbita.create_state_with_input(
    input=language,
    init=(_, _) => (None, @rabbita.none),
    update=(state, language, message, emit) => {
      if message is OpenImport(folder, destination, opener) {
        return (
          Some({
            folder,
            destination,
            title: "",
            preview: None,
            busy: false,
            request_id: "",
            error: "",
          }),
          @modal.show(import_dialog_id, opener~),
        )
      }
      guard state is Some(draft) else { return (state, @rabbita.none) }
      match message {
        OpenImport(_, _, _) => (state, @rabbita.none)
        CloseImport => (None, @rabbita.none)
        ChangeImportFile if !draft.busy =>
          (
            Some({
              ..draft,
              title: "",
              preview: None,
              request_id: "",
              error: "",
            }),
            @rabbita.none,
          )
        EditImportTitle(title) if !draft.busy =>
          (
            Some({
              ..draft,
              title,
              request_id: if title.trim() == draft.title.trim() {
                draft.request_id
              } else {
                ""
              },
              error: "",
            }),
            @rabbita.none,
          )
        SubmitImport if !draft.busy => {
          let headers = Map([])
          if draft.folder is Some(folder) {
            headers["X-Ourdocs-Folder"] = folder
          }
          if draft.preview is Some(preview) {
            let title = draft.title.trim().to_owned()
            if title.is_empty() {
              return (Some({ ..draft, error: "invalid_title", }), @rabbita.none)
            }
            let request_id = if draft.request_id.is_empty() {
              document_request_id()
            } else {
              draft.request_id
            }
            headers["X-Ourdocs-Title"] = encoded(title)
            headers["X-Ourdocs-Import-Digest"] = preview.digest
            headers["X-Ourdocs-Import-Request"] = request_id
            let from = pathname()
            let fragment = location_hash()
            (
              Some({ ..draft, busy: true, request_id, error: "", }),
              transfer_request(
                endpoint,
                owner,
                emit.map(response => FinishedImport(from, fragment, response)),
                file_input=import_file_id,
                headers~,
              ),
            )
          } else {
            (
              Some({ ..draft, busy: true, error: "", }),
              transfer_request(
                endpoint + "/preview",
                owner,
                emit.map(response => PreviewedImport(response)),
                file_input=import_file_id,
                headers~,
              ),
            )
          }
        }
        PreviewedImport(response) => {
          let preview : ImportPreview? = if response.status == 200 {
            Some(@json.from_json(response.data)) catch {
              _ => None
            }
          } else {
            None
          }
          match preview {
            Some(preview) => {
              let title = if preview.title.is_empty() {
                @i18n.text(language, "transfer.untitled")
              } else {
                preview.title
              }
              (
                Some({
                  ..draft,
                  busy: false,
                  title,
                  preview: Some(preview),
                  error: "",
                }),
                @cmd.custom_cmd(
                  _ => focus_import_title(),
                  kind=@cmd.after_render,
                ),
              )
            }
            None =>
              (
                Some({
                  ..draft,
                  busy: false,
                  error: transfer_error_code(response),
                }),
                if response.status == 401 {
                  expired
                } else {
                  @rabbita.none
                },
              )
          }
        }
        FinishedImport(from, fragment, response) => {
          let document : Document? = if response.status == 200 ||
            response.status == 201 {
            Some(@json.from_json(response.data)) catch {
              _ => None
            }
          } else {
            None
          }
          if document is Some(document) {
            let folder = match response.data {
              { "folder_id": String(id), .. } => Some(id)
              { "folder_id": Null, .. } => None
              _ => draft.folder
            }
            return (
              None,
              @rabbita.batch([
                @modal.close(import_dialog_id),
                created(
                  (
                    document,
                    folder,
                    from == pathname() && fragment == location_hash(),
                  ),
                ),
              ]),
            )
          }
          let error = transfer_error_code(response)
          let preview = if error == "changed" { None } else { draft.preview }
          (
            Some({ ..draft, busy: false, preview, error, }),
            if response.status == 401 {
              expired
            } else {
              @rabbita.none
            },
          )
        }
        _ => (state, @rabbita.none)
      }
    },
  )
  (
    state.view2(language, (state, language) => {
      import_dialog(state, endpoint, language, emit)
    }),
    emit,
  )
}

///|
extern "js" fn focus_import_title() -> Unit =
  #|() => document.getElementById('document-import-title')?.focus()

///|
fn import_dialog(
  state : ImportDraft?,
  endpoint : String,
  language : String,
  emit : @rabbita.Emit[ImportMsg],
) -> @html.Html {
  let children = match state {
    None => []
    Some(draft) =>
      [
        h2(
          id="document-import-heading",
          @i18n.text(language, "transfer.import"),
        ),
        form(
          method_="post",
          attrs=Attrs::build()
            .attribute("action", endpoint)
            .aria_labelledby("document-import-heading")
            .on_submit(event => {
              event.prevent_default()
              emit(SubmitImport)
            }),
          [
            p(
              class="folder-form-item",
              @i18n.text(language, "transfer.destination", params={
                "folder": draft.destination,
              }),
            ),
            div(class="folder-field", [
              label(for_=import_file_id, @i18n.text(language, "transfer.file")),
              input(
                id=import_file_id,
                name="source",
                input_type=File,
                accept=".md,.markdown,.zip",
                required=true,
                autofocus=true,
                attrs=Attrs::build()
                  .disabled(draft.busy)
                  .aria_describedby("document-import-file-help"),
                on_change=emit.map(_ => ChangeImportFile),
              ),
              p(
                id="document-import-file-help",
                class="folder-form-item",
                @i18n.text(language, "transfer.fileHelp"),
              ),
            ]),
            if draft.preview is Some(preview) {
              div(class="transfer-review", [
                div(class="folder-field", [
                  label(
                    for_="document-import-title",
                    @i18n.text(language, "transfer.title"),
                  ),
                  @text_field.view(
                    draft.title,
                    emit.map(title => EditImportTitle(title)),
                    size=@text_field.Standard,
                    id="document-import-title",
                    name="title",
                    input_type=Text,
                    required=true,
                    maxlength=200,
                    read_only=draft.busy,
                    attrs=Attrs::build().aria_invalid(
                      (draft.error == "invalid_title").to_string(),
                    ),
                  ),
                ]),
                import_body_preview(preview, language),
                if preview.image_count > 0 {
                  p(
                    class="folder-form-item",
                    @i18n.text(
                      language,
                      "transfer.images",
                      count=preview.image_count,
                    ),
                  )
                } else {
                  nothing
                },
                transfer_warnings(preview.warnings, language),
              ])
            } else {
              nothing
            },
            transfer_alert(draft.error, language),
            p(
              class="folder-form-item",
              attrs=Attrs::build().role("status"),
              if draft.busy {
                @i18n.text(
                  language,
                  if draft.preview is None {
                    "transfer.checking"
                  } else {
                    "transfer.importing"
                  },
                )
              } else {
                ""
              },
            ),
            div(class="ui-modal-actions", [
              button(
                type_="button",
                class="secondary-button",
                disabled=draft.busy,
                on_click=@modal.close(import_dialog_id),
                @i18n.text(language, "transfer.cancel"),
              ),
              button(
                type_="submit",
                class="primary-button",
                disabled=draft.busy,
                @i18n.text(
                  language,
                  if draft.preview is None {
                    "transfer.preview"
                  } else {
                    "transfer.create"
                  },
                ),
              ),
            ]),
          ],
        ),
      ]
  }
  let busy = state.map(draft => draft.busy).unwrap_or(false)
  @modal.view(
    import_dialog_id,
    class="folder-dialog transfer-dialog",
    attrs=Attrs::build()
      .aria_labelledby("document-import-heading")
      .aria_busy(busy.to_string()),
    on_close=emit(CloseImport),
    dismissible=!busy,
    fallback_focus="workspace-main",
    children,
  )
}

///|
fn import_body_preview(
  preview : ImportPreview,
  language : String,
) -> @html.Html {
  div(class="folder-field", [
    @html.h3(
      id="document-import-preview",
      @i18n.text(language, "transfer.previewTitle"),
    ),
    @html.pre(
      class="transfer-preview",
      attrs=Attrs::build()
        .tabindex(0)
        .aria_labelledby("document-import-preview"),
      if preview.preview.trim().is_empty() {
        @i18n.text(language, "transfer.empty")
      } else {
        preview.preview
      },
    ),
    if preview.truncated {
      p(class="folder-form-item", @i18n.text(language, "transfer.previewShort"))
    } else {
      nothing
    },
  ])
}

///|
fn import_menu_action(
  parent : String?,
  destination : String,
  opener : String,
  language : String,
  emit : @rabbita.Emit[ImportMsg],
) -> @html.Html {
  button(
    type_="button",
    class="document-action-item",
    attrs=Attrs::build().aria_haspopup("dialog").aria_controls(import_dialog_id),
    on_click=emit(OpenImport(parent, destination, opener)),
    [icon("upload"), span(@i18n.text(language, "transfer.import"))],
  )
}
