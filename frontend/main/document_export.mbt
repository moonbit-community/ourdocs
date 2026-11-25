///|
let export_dialog_id = "document-export-dialog"

///|
#derive(Eq, FromJson)
struct ExportPreview {
  filename : String
  version : String
  warnings : Array[TransferWarning]
}

///|
#derive(Eq)
struct ExportDraft {
  document : String
  preview : ExportPreview?
  request : String
  busy : Bool
  error : String
}

///|
enum ExportMsg {
  OpenExport(String, String)
  CloseExport
  RetryExport
  PreviewedExport(String, Response)
  DownloadExport
  DownloadedExport(String, Response)
}

///|
fn document_export_component(
  owner : String,
  expired : @rabbita.Cmd,
) -> (@rabbita.Val[ExportDraft?], @rabbita.Emit[ExportMsg]) {
  let prepare = (
    document : String,
    error : String,
    emit : @rabbita.Emit[ExportMsg],
  ) => {
    let request = document_request_id()
    let draft : ExportDraft = {
      document,
      preview: None,
      request,
      busy: true,
      error,
    }
    (
      Some(draft),
      transfer_request(
        "/api/documents/\{encoded(document)}/export/preview",
        owner,
        emit.map(response => PreviewedExport(request, response)),
      ),
    )
  }
  @rabbita.create_state_with_init(init=_ => (None, @rabbita.none), update=(
    state,
    message,
    emit,
  ) => {
    match message {
      OpenExport(document, opener) => {
        let (draft, request) = prepare(document, "", emit)
        (
          draft,
          @rabbita.batch([@modal.show(export_dialog_id, opener~), request]),
        )
      }
      CloseExport => (None, @rabbita.none)
      RetryExport if state is Some(draft) && !draft.busy =>
        prepare(draft.document, "", emit)
      PreviewedExport(request, response) if state is Some(draft) &&
        draft.request == request => {
        let preview : ExportPreview? = if response.status == 200 {
          Some(@json.from_json(response.data)) catch {
            _ => None
          }
        } else {
          None
        }
        (
          Some({
            ..draft,
            preview,
            busy: false,
            error: if preview is None {
              transfer_error_code(response)
            } else {
              draft.error
            },
          }),
          if response.status == 401 {
            expired
          } else {
            @rabbita.none
          },
        )
      }
      DownloadExport if state is Some(draft) &&
        draft.preview is Some(preview) &&
        !draft.busy =>
        (
          Some({ ..draft, busy: true, error: "", }),
          transfer_request(
            "/api/documents/\{encoded(draft.document)}/export",
            owner,
            emit.map(response => DownloadedExport(draft.request, response)),
            headers={ "X-Ourdocs-Export-Version": preview.version },
            download=preview.filename,
          ),
        )
      DownloadedExport(request, response) if state is Some(draft) &&
        draft.request == request => {
        if response.status == 200 {
          return (None, @modal.close(export_dialog_id))
        }
        let error = transfer_error_code(response)
        if error == "changed" {
          return prepare(draft.document, error, emit)
        }
        (
          Some({ ..draft, busy: false, error, }),
          if response.status == 401 {
            expired
          } else {
            @rabbita.none
          },
        )
      }
      _ => (state, @rabbita.none)
    }
  })
}

///|
fn export_menu_action(
  document : String,
  opener : String,
  language : String,
  emit : @rabbita.Emit[ExportMsg],
) -> @html.Html {
  button(
    type_="button",
    class="document-action-item",
    attrs=Attrs::build().aria_haspopup("dialog").aria_controls(export_dialog_id),
    on_click=emit(OpenExport(document, opener)),
    [icon("download"), span(@i18n.text(language, "transfer.export"))],
  )
}

///|
fn export_dialog(
  state : ExportDraft?,
  language : String,
  pending : Bool,
  emit : @rabbita.Emit[ExportMsg],
) -> @html.Html {
  let children = match state {
    None => []
    Some(draft) =>
      [
        h2(
          id="document-export-heading",
          @i18n.text(language, "transfer.export"),
        ),
        if pending {
          p(class="folder-form-item", @i18n.text(language, "transfer.pending"))
        } else {
          nothing
        },
        if draft.preview is Some(preview) {
          @html.fragment([
            p(class="transfer-filename", preview.filename),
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
                "transfer.prepare"
              } else {
                "transfer.downloading"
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
            autofocus=true,
            disabled=draft.busy && draft.preview is Some(_),
            on_click=@modal.close(export_dialog_id),
            @i18n.text(language, "transfer.close"),
          ),
          if draft.preview is Some(_) {
            button(
              type_="button",
              class="primary-button",
              disabled=draft.busy,
              on_click=emit(DownloadExport),
              @i18n.text(
                language,
                if pending {
                  "transfer.downloadSynced"
                } else {
                  "transfer.download"
                },
              ),
            )
          } else if !draft.busy {
            button(
              type_="button",
              class="primary-button",
              on_click=emit(RetryExport),
              @i18n.text(language, "transfer.retry"),
            )
          } else {
            nothing
          },
        ]),
      ]
  }
  let downloading = state
    .map(draft => draft.busy && draft.preview is Some(_))
    .unwrap_or(false)
  @modal.view(
    export_dialog_id,
    class="folder-dialog transfer-dialog transfer-export",
    attrs=Attrs::build().aria_labelledby("document-export-heading"),
    on_close=emit(CloseExport),
    dismissible=!downloading,
    fallback_focus="workspace-main",
    children,
  )
}
