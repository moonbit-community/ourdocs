///|
enum RouteMsg {
  Navigate(@url.UrlRequest)
  Changed(@url.Url)
  VisitFragment(String, String, Array[SearchFragment], @rabbita.Cmd)
}

///|
#derive(Eq)
priv struct RouteLocation {
  path : String
  fragment : String
  activation : Int32
  matches : Array[SearchFragment]
}

///|
fn route_location(
  path : String,
  fragment : String,
  activation : Int32,
  matches~ : Array[SearchFragment] = [],
) -> RouteLocation {
  let fragment = if document_id(path) is None {
    ""
  } else if fragment.has_prefix("block-") {
    if decode_block_fragment(fragment[6:].to_owned()).is_empty() {
      ""
    } else {
      fragment
    }
  } else if fragment.has_prefix("mention-") || fragment.has_prefix("comment-") {
    let id = fragment[8:].to_owned()
    if id.length() == 32 &&
      id.iter().all(c => (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) {
      fragment
    } else {
      ""
    }
  } else {
    ""
  }
  { path, fragment, activation, matches, }
}

///|
fn router_component(
  open_ids : Ref[OpenDocumentState],
  document_visited : Ref[@rabbita.Emit[OpenDocumentMsg]?],
) -> (
  @rabbita.Val[RouteLocation],
  @rabbita.Emit[(String, String, @rabbita.Cmd)],
  @rabbita.Emit[(String, String, Array[SearchFragment], @rabbita.Cmd)],
) {
  fn visit(path : String) -> @rabbita.Cmd {
    match (document_id(path), document_visited.val) {
      (Some(id), Some(emit)) => emit(VisitDocument(id))
      _ => @rabbita.none
    }
  }
  let (route, emit) = @rabbita.create_state_with_init(
    init=_ => (route_location(pathname(), location_hash(), 0), @rabbita.none),
    update=(route, msg, _) => {
      match msg {
        VisitFragment(path, fragment, matches, on_visit) => {
          if path != route.path &&
            !document_navigation_allowed(open_ids.val, path) {
            return (route, @rabbita.none)
          }
          let navigate = if path == route.path && fragment == route.fragment {
            @rabbita.none
          } else {
            @nav.push_url(path + "#" + fragment)
          }
          (
            route_location(path, fragment, route.activation + 1, matches~),
            @rabbita.batch([
              navigate,
              on_visit,
              if path != route.path {
                visit(path)
              } else {
                @rabbita.none
              },
            ]),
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
          } else if next.path == route.path ||
            document_navigation_allowed(open_ids.val, next.path) {
            let navigate = @nav.push_url(url.to_string())
            if next.path != route.path && next.fragment.is_empty() {
              (
                next,
                @rabbita.batch([
                  navigate,
                  reset_route_scroll(),
                  visit(next.path),
                ]),
              )
            } else {
              (
                next,
                @rabbita.batch([
                  navigate,
                  if next.path != route.path {
                    visit(next.path)
                  } else {
                    @rabbita.none
                  },
                ]),
              )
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
          if next.path == route.path && next.fragment == route.fragment {
            (route, @rabbita.none)
          } else if next.path == route.path {
            (next, @rabbita.none)
          } else if document_navigation_allowed(open_ids.val, next.path) {
            (
              next,
              @rabbita.batch([
                visit(next.path),
                if next.fragment.is_empty() {
                  reset_route_scroll()
                } else {
                  @rabbita.none
                },
              ]),
            )
          } else {
            (
              route,
              @nav.push_url(
                route.path +
                (if route.fragment.is_empty() {
                  ""
                } else {
                  "#" + route.fragment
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
  (
    route,
    emit.map(event => VisitFragment(event.0, event.1, [], event.2)),
    emit.map(event => VisitFragment(event.0, event.1, event.2, event.3)),
  )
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
fn document_fragment(
  target : (String, Int32, Array[SearchFragment]),
  prefix : String,
) -> (String, Int32) {
  if target.0.has_prefix(prefix) {
    (target.0[prefix.length():].to_owned(), target.1)
  } else {
    ("", 0)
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
  if path == "/login" ||
    path == "/register" ||
    path == "/forgot-password" ||
    path == "/reset-password" {
    @nav.replace_url(main_space_url(user))
  } else {
    @rabbita.none
  }
}
