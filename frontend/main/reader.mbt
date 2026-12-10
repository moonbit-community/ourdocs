///|
#derive(Eq)
priv struct WorkspacePage {
  content : @html.Html
  pending_export : String?
  document_tools : @html.Html
  show_document_breadcrumb : Bool
  document_panel_available : Bool
  document_loading : Bool
}

///|
fn workspace_page(
  content : @html.Html,
  document_panel_available~ : Bool = false,
  document_loading~ : Bool = false,
) -> WorkspacePage {
  {
    content,
    pending_export: None,
    document_tools: nothing,
    show_document_breadcrumb: false,
    document_panel_available,
    document_loading,
  }
}

///|
fn reader_component(
  id : String,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
  owner : String,
  metadata_changed : @rabbita.Emit[Document],
  active : @rabbita.Val[Bool],
  focus_new : Ref[String?],
  on_saved : @rabbita.Emit[(String, String)],
  refresh_shared : @rabbita.Cmd,
  fragment : @rabbita.Val[(String, Int32, Array[SearchFragment])],
  pending_invitation : Ref[SpaceJoinInvitation?],
  select_space : @rabbita.Emit[(String) -> String],
  export_emit : @rabbita.Emit[ExportMsg],
  panel_memory : DocumentPanelMemory,
) -> @rabbita.Val[WorkspacePage] {
  let (data, refresh) : (@rabbita.Val[LoadState[DocumentData]], _) = resource_component(
    "/api/documents/\{id}",
    expired,
    owner~,
    loaded=doc => metadata_changed(doc.document),
  )
  let space = data.map2(active, (data, active) => {
    if active && data is Ready(doc) && !doc.shared_only() {
      Some(encoded(doc.document.space_id))
    } else {
      None
    }
  })
  let selecting_space = space.switch_by(
    space => {
      guard space is Some(space) else { return @rabbita.Val::constant(()) }
      let (selected, _) = @rabbita.create_state_with_init(
        init=_ => ((), select_space(_ => space)),
        update=(state, _ : Unit, _) => (state, @rabbita.none),
      )
      selected
    },
    by=space => space.unwrap_or(""),
  )
  let reader = data.switch_by(
    data => {
      match data {
        Pending =>
          language.map(language => {
            workspace_page(
              loading_view(language, false),
              document_panel_available=true,
              document_loading=true,
            )
          })
        Ready(data) => {
          let body = document_editor_component(
            data,
            language,
            on_saved,
            metadata_changed,
            active,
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
  reader.map2(selecting_space, (page, _) => page)
}
