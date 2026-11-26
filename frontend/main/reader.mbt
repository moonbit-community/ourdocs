///|
#derive(Eq)
priv struct WorkspacePage {
  content : @html.Html
  pending_export : String?
  document_tools : @html.Html
  show_document_breadcrumb : Bool
  document_panel_available : Bool
}

///|
fn workspace_page(
  content : @html.Html,
  document_panel_available~ : Bool = false,
) -> WorkspacePage {
  {
    content,
    pending_export: None,
    document_tools: nothing,
    show_document_breadcrumb: false,
    document_panel_available,
  }
}

///|
fn reader_component(
  id : String,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
  select_space : @rabbita.Emit[(String) -> String],
  owner : String,
  metadata_changed : @rabbita.Emit[Document],
  focus_new : Bool,
  on_saved : @rabbita.Emit[(String, String)],
  refresh_shared : @rabbita.Cmd,
  fragment : @rabbita.Val[(String, Int32)],
  pending_invitation : Ref[SpaceJoinInvitation?],
  export_emit : @rabbita.Emit[ExportMsg],
  panel_memory : DocumentPanelMemory,
) -> @rabbita.Val[WorkspacePage] {
  let (data, refresh) : (@rabbita.Val[LoadState[DocumentData]], _) = resource_component(
    "/api/documents/\{id}",
    expired,
    owner~,
    loaded=doc => {
      if doc.shared_only() {
        @rabbita.none
      } else {
        @rabbita.batch([
          select_space(_ => encoded(doc.document.space_id)),
          metadata_changed(doc.document),
        ])
      }
    },
  )
  data.switch_by(
    data => {
      match data {
        Pending =>
          language.map(language => {
            workspace_page(
              loading_view(language, false),
              document_panel_available=true,
            )
          })
        Ready(data) => {
          let body = document_editor_component(
            data,
            language,
            on_saved,
            metadata_changed,
            focus_new,
            owner,
            @rabbita.batch([refresh(Refresh), refresh_shared]),
            fragment,
            expired,
            export_emit,
            panel_memory,
          )
          if pending_invitation.val is Some(invitation) &&
            invitation.document == data.document.id {
            pending_invitation.val = None
            if data.shared_only() {
              let dialog = space_join_dialog(
                invitation, owner, language, expired,
              )
              return body.map2(dialog, (body, dialog) => {
                ..body,
                content: @html.fragment([body.content, dialog]),
              })
            }
          }
          body
        }
        Unavailable(error) =>
          language.map(language => {
            workspace_page(failure_view(language, error, refresh(Refresh)))
          })
      }
    },
    by=data => {
      match data {
        Pending => "pending"
        Ready(_) => "ready"
        Unavailable(error) => error
      }
    },
  )
}
