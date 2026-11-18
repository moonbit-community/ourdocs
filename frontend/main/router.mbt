///|
enum RouteMsg {
  Navigate(@url.UrlRequest)
  Changed(@url.Url)
}

///|
fn router_component() -> @rabbita.Val[String] {
  let (path, _) = @rabbita.create_state_with_init(
    init=_ => (pathname(), @rabbita.none),
    update=(path, msg, _) => {
      match msg {
        Navigate(Internal(url)) =>
          if "/\{url.path}" == path {
            (path, @rabbita.none)
          } else if navigation_allowed() {
            ("/\{url.path}", @nav.push_url(url.to_string()))
          } else {
            (path, @rabbita.none)
          }
        // Full navigations use beforeunload; keep dirty ownership until disposal.
        Navigate(External(url)) => (path, @nav.load(url))
        Changed(url) =>
          if "/\{url.path}" == path {
            (path, @rabbita.none)
          } else if navigation_allowed() {
            ("/\{url.path}", @nav.scroll_to_top(behavior=Instant))
          } else {
            (path, @nav.push_url(path))
          }
      }
    },
    subscriptions=(_, emit) => {
      @sub.batch([
        @sub.on_url_request(emit.map(url => Navigate(url))),
        @sub.on_url_changed(emit.map(url => Changed(url))),
      ])
    },
  )
  path
}

///|
fn document_id(path : String) -> String? {
  if path.has_prefix("/documents/") && path.length() > 11 {
    Some(path[11:].to_owned())
  } else {
    None
  }
}

///|
fn main_space_url(user : User) -> String {
  "/spaces/\{encoded(user.main_space_id)}"
}

///|
fn document_share_path(path : String) -> Bool {
  path == "/shared" || path.has_prefix("/shared/")
}

///|
fn enter_workspace(user : User) -> @rabbita.Cmd {
  let path = pathname()
  if !document_share_path(path) && !pending_document_share().is_empty() {
    return @nav.replace_url("/shared")
  }
  let invitation = pending_invitation("")
  if !invitation.is_empty() && !path.has_prefix("/invitations/") {
    return @nav.replace_url("/invitations/" + invitation)
  }
  if path == "/" ||
    path == "/login" ||
    path == "/register" ||
    path == "/forgot-password" ||
    path == "/reset-password" {
    @nav.replace_url(main_space_url(user))
  } else {
    @rabbita.none
  }
}
