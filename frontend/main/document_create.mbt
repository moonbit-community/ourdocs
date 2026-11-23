///|
#derive(Eq)
struct CreateModel {
  request_id : String
  title : String
  folder : String?
  busy : Bool
  error : String
}

///|
enum CreateMsg {
  Create(String, String?)
  CreatedResponse(Response)
}

///|
fn create_document_component(
  space_id : String,
  folder : @rabbita.Val[String?],
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
  created : @rabbita.Emit[(Document, String?)],
  owner : String,
) -> @rabbita.Val[@html.Html] {
  let (state, emit) = @rabbita.create_state_with_init(
    init=_ => {
      (
        { request_id: "", title: "", folder: None, busy: false, error: "", },
        @rabbita.none,
      )
    },
    update=(state, message, emit) => {
      match message {
        Create(_, _) if state.busy => (state, @rabbita.none)
        Create(title, folder) => {
          let fresh = state.request_id.is_empty() || state.folder != folder
          let request_id = if fresh {
            document_request_id()
          } else {
            state.request_id
          }
          let title = if fresh { title } else { state.title }
          (
            { request_id, title, folder, busy: true, error: "", },
            request(
              "/api/spaces/\{space_id}/documents",
              "POST",
              {
                "request_id": Json(request_id),
                "title": Json(title),
                "folder_id": folder_id_json(folder),
              },
              emit.map(response => CreatedResponse(response)),
              owner~,
            ),
          )
        }
        CreatedResponse(response) =>
          if response.status == 200 || response.status == 201 {
            try {
              let document : Document = @json.from_json(response.data)
              (
                {
                  request_id: "",
                  title: "",
                  folder: None,
                  busy: false,
                  error: "",
                },
                created(
                  (
                    document,
                    match response.data {
                      { "folder_id": String(id), .. } => Some(id)
                      { "folder_id": Null, .. } => None
                      _ => state.folder
                    },
                  ),
                ),
              )
            } catch {
              _ => ({ ..state, busy: false, error: "server", }, @rabbita.none)
            }
          } else if response.status == 401 {
            ({ ..state, busy: false, }, expired)
          } else {
            (
              { ..state, busy: false, error: response_error(response), },
              @rabbita.none,
            )
          }
      }
    },
  )
  state.view3(language, folder, (state, language, folder) => {
    let error = if state.folder == folder { state.error } else { "" }
    div(class="document-create", [
      button(
        class="primary-button",
        disabled=state.busy,
        on_click=emit(
          Create(@i18n.text(language, "documents.untitled"), folder),
        ),
        attrs=Attrs::build()
          .data_set("create-document", "")
          .aria_busy(if state.busy { "true" } else { "false" }),
        @i18n.text(
          language,
          if state.busy {
            "documents.creating"
          } else if error.is_empty() {
            "documents.create"
          } else {
            "documents.retryCreate"
          },
        ),
      ),
      if error.is_empty() {
        nothing
      } else {
        p(
          class="document-create-error",
          attrs=Attrs::build().role("alert"),
          @i18n.text(language, "error." + error),
        )
      },
    ])
  })
}
