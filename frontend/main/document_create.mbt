///|
#derive(Eq)
struct CreateModel {
  request_id : String
  title : String
  busy : Bool
  error : String
}

///|
enum CreateMsg {
  Create(String)
  CreatedResponse(Response)
}

///|
fn create_document_component(
  space_id : String,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
  created : @rabbita.Emit[Document],
  owner : String,
) -> @rabbita.Val[@html.Html] {
  let (state, emit) = @rabbita.create_state_with_init(
    init=_ => {
      ({ request_id: "", title: "", busy: false, error: "", }, @rabbita.none)
    },
    update=(state, message, emit) => {
      match message {
        Create(_) if state.busy => (state, @rabbita.none)
        Create(title) => {
          let request_id = if state.request_id.is_empty() {
            document_request_id()
          } else {
            state.request_id
          }
          let title = if state.request_id.is_empty() {
            title
          } else {
            state.title
          }
          (
            { request_id, title, busy: true, error: "", },
            request(
              "/api/spaces/\{space_id}/documents",
              "POST",
              { "request_id": request_id, "title": title },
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
                { request_id: "", title: "", busy: false, error: "", },
                created(document),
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
  state.view2(language, (state, language) => {
    div(class="document-create", [
      button(
        class="primary-button",
        disabled=state.busy,
        on_click=emit(Create(@i18n.text(language, "documents.untitled"))),
        attrs=Attrs::build()
          .data_set("create-document", "")
          .aria_busy(if state.busy { "true" } else { "false" }),
        @i18n.text(
          language,
          if state.busy {
            "documents.creating"
          } else if state.error.is_empty() {
            "documents.create"
          } else {
            "documents.retryCreate"
          },
        ),
      ),
      if state.error.is_empty() {
        nothing
      } else {
        p(
          class="document-create-error",
          attrs=Attrs::build().role("alert"),
          @i18n.text(language, "error." + state.error),
        )
      },
    ])
  })
}
