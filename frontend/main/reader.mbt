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
) -> @rabbita.Val[(@html.Html, String?)] {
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
          language.map(language => (loading_view(language, false), None))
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
          )
          if pending_invitation.val is Some(invitation) &&
            invitation.document == data.document.id {
            pending_invitation.val = None
            if data.shared_only() {
              let dialog = space_join_dialog(
                invitation, owner, language, expired,
              )
              return body.map2(dialog, (body, dialog) => {
                (@html.fragment([body.0, dialog]), body.1)
              })
            }
          }
          body
        }
        Unavailable(error) =>
          language.map(language => {
            (failure_view(language, error, refresh(Refresh)), None)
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
