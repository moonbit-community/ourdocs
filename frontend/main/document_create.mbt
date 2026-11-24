///|
#derive(Eq)
struct CreateAttempt {
  request_id : String
  title : String
  error : String
}

///|
#derive(Eq)
struct CreateModel {
  attempts : Map[String, CreateAttempt]
  busy : Bool
}

///|
enum CreateMsg {
  Create(String, String?, sidebar~ : Bool)
  CreatedResponse(String, String, String?, Bool, Response)
}

///|
fn create_document_component(
  space : String,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
  created : @rabbita.Emit[(Document, String?, Bool)],
  owner : String,
) -> (@rabbita.Val[CreateModel], @rabbita.Emit[CreateMsg]) {
  @rabbita.create_state_with_input(
    input=language,
    init=(_, _) => ({ attempts: Map([]), busy: false, }, @rabbita.none),
    update=(state, language, message, emit) => {
      match message {
        Create(_, _, ..) if state.busy => (state, @rabbita.none)
        Create(title, folder, sidebar~) => {
          let key = folder.unwrap_or("")
          let attempt = match state.attempts.get(key) {
            Some(attempt) => { ..attempt, error: "", }
            None => { request_id: document_request_id(), title, error: "", }
          }
          let attempts = state.attempts.copy()
          attempts[key] = attempt
          let from = pathname()
          let fragment = location_hash()
          (
            { attempts, busy: true, },
            request(
              "/api/spaces/\{space}/documents",
              "POST",
              {
                "request_id": Json(attempt.request_id),
                "title": Json(attempt.title),
                "folder_id": folder_id_json(folder),
              },
              emit.map(response => {
                CreatedResponse(from, fragment, folder, sidebar, response)
              }),
              owner~,
            ),
          )
        }
        CreatedResponse(from, fragment, folder, sidebar, response) => {
          let key = folder.unwrap_or("")
          let attempts = state.attempts.copy()
          let state = { attempts, busy: false, }
          if response.status == 401 {
            return (state, expired)
          }
          if response.status == 200 || response.status == 201 {
            let document : Document? = Some(@json.from_json(response.data)) catch {
              _ => None
            }
            if document is Some(document) {
              attempts.remove(key)
              let actual_folder = match response.data {
                { "folder_id": String(id), .. } => Some(id)
                { "folder_id": Null, .. } => None
                _ => folder
              }
              return (
                state,
                @rabbita.batch([
                  @toast.dismiss("documents:create:" + space),
                  created(
                    (
                      document,
                      actual_folder,
                      from == pathname() && fragment == location_hash(),
                    ),
                  ),
                ]),
              )
            }
          }
          let error = response_error(response)
          if attempts.get(key) is Some(attempt) {
            attempts[key] = { ..attempt, error, }
          }
          (
            state,
            if sidebar {
              @toast.show(
                "documents:create:" + space,
                @i18n.text(language, "error.documents.sidebarCreate"),
                tone=Error,
              )
            } else {
              @rabbita.none
            },
          )
        }
      }
    },
  )
}

///|
fn CreateModel::error_in(self : CreateModel, folder : String?) -> String {
  self.attempts
  .get(folder.unwrap_or(""))
  .map(attempt => attempt.error)
  .unwrap_or("")
}

///|
fn create_document_label(
  state : CreateModel,
  language : String,
  folder : String?,
) -> String {
  @i18n.text(
    language,
    if state.busy {
      "documents.creating"
    } else if state.error_in(folder).is_empty() {
      "documents.create"
    } else {
      "documents.retryCreate"
    },
  )
}

///|
fn create_document_view(
  state : CreateModel,
  language : String,
  folder : String?,
  emit : @rabbita.Emit[CreateMsg],
) -> @html.Html {
  let error = state.error_in(folder)
  div(class="document-create", [
    button(
      class="primary-button",
      disabled=state.busy,
      on_click=emit(
        Create(
          @i18n.text(language, "documents.untitled"),
          folder,
          sidebar=false,
        ),
      ),
      attrs=Attrs::build()
        .data_set("create-document", "")
        .aria_busy(state.busy.to_string()),
      create_document_label(state, language, folder),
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
}
