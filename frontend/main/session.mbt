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
  ProfileChanged(String, String)
  UsernameChanged(String)
  VerifyIdentity(Bool)
  IdentityResponse(Int32, Response)
}

///|
fn session_component() -> (
  @rabbita.Val[SessionState],
  @rabbita.Emit[SessionMsg],
) {
  let epoch : Ref[Int32] = { val: 0, }
  let verifying : Ref[Bool] = { val: false, }
  let account_changed : Ref[Bool] = { val: false, }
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
        UsernameChanged(username) =>
          if state.user is Some(user) {
            epoch.val += 1
            let user = { ..user, username, }
            persist_user(user)
            ({ ..state, user: Some(user), }, @rabbita.none)
          } else {
            (state, @rabbita.none)
          }
        ProfileChanged(name, version) =>
          if state.user is Some(user) {
            let user = {
              ..user,
              display_name: name,
              avatar_version: Some(version),
            }
            persist_user(user)
            ({ ..state, user: Some(user), }, @rabbita.none)
          } else {
            (state, @rabbita.none)
          }
        Authenticated(user) => {
          epoch.val += 1
          persist_user(user)
          (
            { user: Some(user), checking: false, busy: false, error: "", },
            enter_workspace(user),
          )
        }
        Restored(response) =>
          if response.status == 401 {
            forget_local_user()
            (
              { user: None, checking: false, busy: false, error: "", },
              @rabbita.none,
            )
          } else if response.status == 200 {
            try {
              let user : User = @json.from_json(response.data)
              persist_user(user)
              if state.user.map(current => current.id) != Some(user.id) &&
                has_unsaved() {
                ({ ..state, error: "accountChanged", }, @rabbita.none)
              } else {
                (
                  { user: Some(user), checking: false, busy: false, error: "", },
                  enter_workspace(user),
                )
              }
            } catch {
              _ =>
                ({ ..state, checking: false, error: "server", }, @rabbita.none)
            }
          } else if response.status == 0 && cached_user() is Some(user) {
            (
              {
                user: Some(user),
                checking: false,
                busy: false,
                error: "offlineSession",
              },
              enter_workspace(user),
            )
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
            epoch.val += 1
            forget_local_user()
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
        Expired => {
          epoch.val += 1
          forget_local_user()
          (
            { user: None, checking: false, busy: false, error: "session", },
            @rabbita.none,
          )
        }
        VerifyIdentity(_) if state.user is Some(_) && !verifying.val => {
          verifying.val = true
          let revision = epoch.val
          (
            state,
            request(
              "/api/me",
              "GET",
              Json::null(),
              emit.map(response => IdentityResponse(revision, response)),
            ),
          )
        }
        VerifyIdentity(true) if verifying.val => {
          account_changed.val = true
          (state, @rabbita.none)
        }
        VerifyIdentity(_) => (state, @rabbita.none)
        IdentityResponse(revision, response) => {
          verifying.val = false
          if account_changed.val {
            account_changed.val = false
            return (state, emit(VerifyIdentity(false)))
          }
          if revision != epoch.val || state.user is None {
            return (state, @rabbita.none)
          }
          if response.status == 200 {
            try {
              let user : User = @json.from_json(response.data)
              persist_user(user)
              if state.user.map(current => current.id) != Some(user.id) &&
                has_unsaved() {
                ({ ..state, error: "accountChanged", }, @rabbita.none)
              } else {
                (
                  {
                    ..state,
                    user: Some(user),
                    error: if state.error == "offlineSession" ||
                      state.error == "accountChanged" ||
                      state.error == "session" {
                      ""
                    } else {
                      state.error
                    },
                  },
                  @rabbita.none,
                )
              }
            } catch {
              _ => (state, @rabbita.none)
            }
          } else if response.status == 401 {
            forget_local_user()
            if has_unsaved() {
              ({ ..state, error: "session", }, @rabbita.none)
            } else {
              (
                { user: None, checking: false, busy: false, error: "session", },
                @rabbita.none,
              )
            }
          } else {
            (state, @rabbita.none)
          }
        }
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
    subscriptions=(state, emit) => {
      if state.user is Some(_) {
        foreground_refresh(
          "session-identity",
          60000,
          emit.map(changed => VerifyIdentity(changed)),
          watch_account=true,
        )
      } else {
        @sub.batch([])
      }
    },
  )
}
