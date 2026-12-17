///|
fn main {
  prepare_offline_shell()
  @rabbita.new(() => {
    let _ = setup_product_i18n()
    let open_ids : Ref[OpenDocumentState] = { val: empty_open_documents, }
    let document_visited : Ref[@rabbita.Emit[OpenDocumentMsg]?] = { val: None, }
    let (route, visit_notification, visit_search_result) = router_component(
      open_ids, document_visited,
    )
    let path = route.map(route => route.path)
    let (session, emit) = session_component()
    let (language, locale, theme, change_theme) = locale_component(
      session,
      emit(Expired),
    )
    let page = session.switch_by(
      state => {
        if state.checking || state.user is None {
          open_ids.val = empty_open_documents
          document_visited.val = None
        }
        if state.checking {
          language.view(language => loading_view(language, true))
        } else if state.user is Some(user) {
          authenticated_component(
            user, session, emit, route, language, theme, change_theme, visit_notification,
            visit_search_result, open_ids, document_visited,
          )
        } else if state.error == "network" || state.error == "server" {
          language.view(language => {
            failure_view(language, state.error, emit(RetrySession))
          })
        } else {
          signed_out_component(
            path,
            language,
            locale,
            session.map(state => state.error),
            emit.map(user => Authenticated(user)),
          )
        }
      },
      by=state => {
        if state.checking {
          "checking"
        } else if state.user is Some(user) {
          "user:\{user.id}"
        } else if state.error == "network" || state.error == "server" {
          "failure"
        } else {
          "login"
        }
      },
    )
    let toasts = @toast.view(toast_labels(language))
    page.view4(shell_update_component(language), @tooltip.view(), toasts, (
      page,
      update,
      tooltip,
      toasts,
    ) => div([page, update, tooltip, toasts]))
  }).mount("app")
}

///|
fn toast_labels(
  language : @rabbita.Val[String],
) -> @rabbita.Val[(String, String)] {
  language.map(language => {
    (
      @i18n.text(language, "toast.notifications"),
      @i18n.text(language, "toast.dismiss"),
    )
  })
}
