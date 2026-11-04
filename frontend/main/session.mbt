///|
#derive(Eq)
struct SessionState {
  user : User?
  checking : Bool
  busy : Bool
  error : String
}

///|
enum SessionMsg {
  Restored(Response)
  Authenticated(User)
  Logout
  LoggedOut(Response)
  Expired
  RetrySession
}

///|
fn session_component() -> (
  @rabbita.Val[SessionState],
  @rabbita.Emit[SessionMsg],
) {
  @rabbita.create_state_with_init(
    init=emit => {
      (
        { user: None, checking: true, busy: false, error: "", },
        request(
          "/api/me",
          "GET",
          Json::null(),
          emit.map(response => Restored(response)),
        ),
      )
    },
    update=(state, msg, emit) => {
      match msg {
        Authenticated(user) =>
          (
            { user: Some(user), checking: false, busy: false, error: "", },
            enter_workspace(user),
          )
        Restored(response) =>
          if response.status == 401 {
            (
              { user: None, checking: false, busy: false, error: "", },
              @rabbita.none,
            )
          } else if response.status == 200 {
            try {
              let user : User = @json.from_json(response.data)
              (
                { user: Some(user), checking: false, busy: false, error: "", },
                enter_workspace(user),
              )
            } catch {
              _ =>
                ({ ..state, checking: false, error: "server", }, @rabbita.none)
            }
          } else {
            (
              { ..state, checking: false, error: response_error(response), },
              @rabbita.none,
            )
          }
        Logout if state.busy => (state, @rabbita.none)
        Logout if !navigation_allowed() => (state, @rabbita.none)
        Logout =>
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/logout",
              "POST",
              Json::null(),
              emit.map(response => LoggedOut(response)),
            ),
          )
        LoggedOut(response) =>
          if response.status == 204 || response.status == 401 {
            (
              { user: None, checking: false, busy: false, error: "", },
              @nav.replace_url("/login"),
            )
          } else {
            (
              { ..state, busy: false, error: response_error(response), },
              @rabbita.none,
            )
          }
        Expired =>
          (
            { user: None, checking: false, busy: false, error: "session", },
            @rabbita.none,
          )
        RetrySession =>
          (
            { ..state, checking: true, error: "", },
            request(
              "/api/me",
              "GET",
              Json::null(),
              emit.map(response => Restored(response)),
            ),
          )
      }
    },
  )
}
