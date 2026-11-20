///|
enum RouteMsg {
  Navigate(@url.UrlRequest)
  Changed(@url.Url)
  VisitMention(String, String, @rabbita.Cmd)
}

///|
#derive(Eq)
priv struct RouteLocation {
  path : String
  mention : String
  activation : Int32
}

///|
fn route_location(
  path : String,
  fragment : String,
  activation : Int32,
) -> RouteLocation {
  let mention = if path.has_prefix("/documents/") &&
    fragment.has_prefix("mention-") {
    let id = fragment[8:].to_owned()
    if id.length() == 32 &&
      id.iter().all(c => (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) {
      id
    } else {
      ""
    }
  } else {
    ""
  }
  { path, mention, activation, }
}

///|
fn router_component() -> (
  @rabbita.Val[RouteLocation],
  @rabbita.Emit[(String, String, @rabbita.Cmd)],
) {
  let (route, emit) = @rabbita.create_state_with_init(
    init=_ => (route_location(pathname(), location_hash(), 0), @rabbita.none),
    update=(route, msg, _) => {
      match msg {
        VisitMention(path, mention, mark_read) => {
          if path != route.path && !navigation_allowed() {
            return (route, @rabbita.none)
          }
          let navigate = if path == route.path && mention == route.mention {
            @rabbita.none
          } else {
            @nav.push_url(path + "#mention-" + mention)
          }
          (
            { path, mention, activation: route.activation + 1, },
            @rabbita.batch([navigate, mark_read]),
          )
        }
        Navigate(Internal(url)) => {
          let next = route_location(
            "/\{url.path}",
            url.fragment.unwrap_or(""),
            route.activation,
          )
          if next == route {
            (route, @rabbita.none)
          } else if next.path == route.path || navigation_allowed() {
            let navigate = @nav.push_url(url.to_string())
            if next.path != route.path && next.mention.is_empty() {
              (next, @rabbita.batch([navigate, reset_route_scroll()]))
            } else {
              (next, navigate)
            }
          } else {
            (route, @rabbita.none)
          }
        }
        // Full navigations use beforeunload; keep dirty ownership until disposal.
        Navigate(External(url)) => (route, @nav.load(url))
        Changed(url) => {
          let next = route_location(
            "/\{url.path}",
            url.fragment.unwrap_or(""),
            route.activation,
          )
          if next == route {
            (route, @rabbita.none)
          } else if next.path == route.path {
            (next, @rabbita.none)
          } else if navigation_allowed() {
            (
              next,
              if next.mention.is_empty() {
                reset_route_scroll()
              } else {
                @rabbita.none
              },
            )
          } else {
            (
              route,
              @nav.push_url(
                route.path +
                (if route.mention.is_empty() {
                  ""
                } else {
                  "#mention-" + route.mention
                }),
              ),
            )
          }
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
  (route, emit.map(event => VisitMention(event.0, event.1, event.2)))
}

///|
fn reset_route_scroll() -> @rabbita.Cmd {
  @cmd.custom_cmd(_ => scroll_route_to_top(), kind=@cmd.after_render)
}

///|
extern "js" fn scroll_route_to_top() -> Unit =
  #|() => (document.querySelector('.main-panel') || window).scrollTo({ top: 0, left: 0, behavior: 'instant' })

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
