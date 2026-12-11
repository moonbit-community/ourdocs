///|
extern "js" fn pending_document_share() -> String =
  #|() => {
  #|  const valid = token => /^[a-f0-9]{64}$/.test(token);
  #|  const path = location.pathname;
  #|  const direct = path.startsWith('/shared/');
  #|  // Continue to accept links copied from the original preview.
  #|  const token = direct ? path.slice('/shared/'.length) : path === '/shared' ? location.hash.slice(1) : '';
  #|  try {
  #|    if (valid(token)) sessionStorage.setItem('ourdocs.pending-share', token);
  #|    else if (direct) return '';
  #|    const pending = sessionStorage.getItem('ourdocs.pending-share') || '';
  #|    return valid(pending) ? pending : '';
  #|  } catch { return valid(token) ? token : ''; }
  #|}

///|
extern "js" fn clear_document_share() -> Unit =
  #|() => { try { sessionStorage.removeItem('ourdocs.pending-share'); } catch {} }

///|
extern "js" fn document_share_url(token : String) -> String =
  #|token => new URL('/shared/' + token, location.origin).href

///|
#derive(Eq, @json.FromJson)
struct SharedDocuments {
  documents : Array[Document]
}

///|
priv struct SpaceJoinInvitation {
  document : String
  name : String
  token : String
}

///|
fn claim_document_link(
  owner : String,
  token : String,
  join_space : Bool,
  emit : @rabbita.Emit[Response],
) -> @rabbita.Cmd {
  request(
    "/api/document-shares/claim",
    "POST",
    { "token": Json(token), "join_space": Json(join_space) },
    emit,
    owner~,
  )
}

///|
fn claim_share_component(
  owner : String,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
  claimed : @rabbita.Cmd,
  invitation : Ref[SpaceJoinInvitation?],
) -> @rabbita.Val[@html.Html] {
  let token = pending_document_share()
  let (state, emit) = @rabbita.create_state_with_init(
    init=emit => {
      if token.is_empty() {
        ("missing", @rabbita.none)
      } else {
        ("", claim_document_link(owner, token, false, emit))
      }
    },
    update=(_, response : Response, _) => {
      if response.status == 401 {
        ("session", expired)
      } else if response.status == 200 &&
        response.data is { "id": String(document), .. } {
        clear_document_share()
        invitation.val = match response.data {
          { "invited_space": String(name), .. } =>
            Some({ document, name, token, })
          _ => None
        }
        (
          "",
          @rabbita.batch([
            claimed,
            @nav.replace_url("/documents/" + encoded(document)),
          ]),
        )
      } else {
        if response.status == 404 {
          clear_document_share()
        }
        (response_error(response), @rabbita.none)
      }
    },
  )
  state.view2(language, (state, language) => {
    if state.is_empty() {
      loading_view(language, false)
    } else {
      failure_view(
        language,
        state,
        if state == "missing" {
          @nav.replace_url("/")
        } else {
          claim_document_link(owner, token, false, emit)
        },
      )
    }
  })
}

///|
priv enum SpaceJoinMsg {
  ConfirmSpaceJoin
  SpaceJoinResult(Response)
}

///|
fn space_join_dialog(
  invitation : SpaceJoinInvitation,
  owner : String,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
) -> @rabbita.Val[@html.Html] {
  let id = "document-space-join"
  let heading = "document-heading"
  let (state, emit) = @rabbita.create_state_with_init(
    init=_ => ((false, ""), @modal.show(id, opener=heading)),
    update=(state, msg, emit) => {
      match msg {
        ConfirmSpaceJoin if !state.0 =>
          (
            (true, ""),
            claim_document_link(
              owner,
              invitation.token,
              true,
              emit.map(response => SpaceJoinResult(response)),
            ),
          )
        SpaceJoinResult({ status: 401, .. }) => ((false, ""), expired)
        SpaceJoinResult({ status: 200, data: { "space_id": String(_), .. }, }) =>
          ((true, ""), @nav.load("/documents/" + encoded(invitation.document)))
        SpaceJoinResult({ status: 404, .. }) =>
          ((false, "share.joinUnavailable"), @rabbita.none)
        SpaceJoinResult(_) => ((false, "share.joinFailed"), @rabbita.none)
        _ => (state, @rabbita.none)
      }
    },
  )
  state.view2(language, (state, language) => {
    let (busy, error) = state
    @modal.view(
      id,
      class="ui-modal-confirm",
      attrs=Attrs::build()
        .aria_labelledby(id + "-title")
        .aria_describedby(id + "-description")
        .aria_busy(busy.to_string()),
      dismissible=!busy,
      fallback_focus=heading,
      [
        h2(id=id + "-title", @i18n.text(language, "share.joinSpace")),
        p(
          id=id + "-description",
          @i18n.text(language, "share.joinSpaceConfirm", params={
            "name": invitation.name,
          }),
        ),
        if error.is_empty() {
          nothing
        } else {
          p(
            class="comment-panel-notice",
            attrs=Attrs::build().role("alert"),
            @i18n.text(language, error),
          )
        },
        form(method_="dialog", class="ui-modal-actions", [
          button(
            type_="submit",
            class="secondary-button",
            disabled=busy,
            autofocus=true,
            @i18n.text(language, "share.declineJoin"),
          ),
          button(
            type_="button",
            class="primary-button",
            disabled=busy || error == "share.joinUnavailable",
            on_click=emit(ConfirmSpaceJoin),
            @i18n.text(
              language,
              if busy {
                "account.working"
              } else {
                "share.joinSpace"
              },
            ),
          ),
        ]),
      ],
    )
  })
}

///|
#derive(Eq, @json.FromJson)
struct ShareLink {
  id : String
  role : String
}

///|
#derive(Eq, @json.FromJson)
struct SharePerson {
  id : String
  name : String
  role : String
}

///|
#derive(Eq, @json.FromJson)
struct ShareDetails {
  links : Array[ShareLink]
  people : Array[SharePerson]
  can_invite : Bool?
}

///|
#derive(Eq)
struct SharePanel {
  details : ShareDetails
  role : String
  issued : String
  issued_role : String
  url : String
  busy : Bool
  notice : String
}

///|
enum ShareMsg {
  OpenShare
  SetShareRole(String)
  CreateShare
  RemoveShare(String, String)
  ShareResponse(String, Response)
}

///|
fn document_share_component(
  id : String,
  owner : String,
  language : @rabbita.Val[String],
  dialog : String,
) -> (@rabbita.Val[@html.Html], @rabbita.Cmd) {
  let path = "/api/documents/" + encoded(id) + "/shares"
  let (state, emit) = @rabbita.create_state_with_init(
    init=_ => {
      (
        {
          details: { links: [], people: [], can_invite: None, },
          role: "viewer",
          issued: "",
          issued_role: "",
          url: "",
          busy: false,
          notice: "",
        },
        @rabbita.none,
      )
    },
    update=(state, msg, emit) => {
      let load = request(
        path,
        "GET",
        Json::null(),
        emit.map(r => ShareResponse("list", r)),
        owner~,
      )
      match msg {
        OpenShare if !state.busy => ({ ..state, busy: true, notice: "", }, load)
        SetShareRole(role) => ({ ..state, role, }, @rabbita.none)
        CreateShare if !state.busy =>
          (
            { ..state, busy: true, notice: "", },
            request(
              path,
              "POST",
              { "role": Json(state.role) },
              emit.map(r => ShareResponse("create", r)),
              owner~,
            ),
          )
        RemoveShare(group, key) if !state.busy =>
          (
            { ..state, busy: true, notice: "", },
            request(
              path + "/" + group + "/" + encoded(key),
              "DELETE",
              Json::null(),
              emit.map(r => ShareResponse(key, r)),
              owner~,
            ),
          )
        ShareResponse(kind, response) =>
          if kind == "list" && response.status == 200 {
            let details = @json.from_json(response.data) catch {
              _ => state.details
            }
            let role = if state.role == "space_member" &&
              details.can_invite != Some(true) {
              "viewer"
            } else {
              state.role
            }
            ({ ..state, details, role, busy: false, }, @rabbita.none)
          } else if kind == "create" &&
            response.status == 201 &&
            response.data
            is {
              "token": String(token),
              "id": String(issued),
              "role": String(issued_role),
              ..
            } {
            (
              { ..state, issued, issued_role, url: document_share_url(token), },
              load,
            )
          } else if response.status == 204 {
            (
              {
                ..state,
                url: if kind == state.issued {
                  ""
                } else {
                  state.url
                },
              },
              load,
            )
          } else {
            ({ ..state, busy: false, notice: "share.error", }, @rabbita.none)
          }
        _ => (state, @rabbita.none)
      }
    },
  )
  (
    state.view2(language, (state, language) => {
      share_panel_view(state, language, dialog, emit)
    }),
    emit(OpenShare),
  )
}

///|
fn share_role(language : String, role : String) -> String {
  @i18n.text(
    language,
    match role {
      "editor" => "share.editor"
      "space_member" => "share.joinSpace"
      _ => "share.viewer"
    },
  )
}

///|
fn share_panel_view(
  state : SharePanel,
  language : String,
  dialog : String,
  emit : @rabbita.Emit[ShareMsg],
) -> @html.Html {
  let roles = [
    ("viewer", share_role(language, "viewer")),
    ("editor", share_role(language, "editor")),
  ]
  if state.details.can_invite == Some(true) {
    roles.push(("space_member", share_role(language, "space_member")))
  }
  let invites = state.role == "space_member"
  let role_attrs = Attrs::build()
  div(class="document-share-body", [
    div(class="document-share-create", [
      @select.view(
        "document-share-role",
        @i18n.text(language, "share.permission"),
        state.role,
        roles,
        emit.map(role => SetShareRole(role)),
        attrs=if invites {
          role_attrs.aria_describedby("document-share-join-hint")
        } else {
          role_attrs
        },
      ),
      button(
        type_="button",
        class="primary-button",
        disabled=state.busy,
        on_click=emit(CreateShare),
        @i18n.text(language, "share.create"),
      ),
    ]),
    if invites {
      p(
        class="document-share-notice",
        id="document-share-join-hint",
        @i18n.text(language, "share.joinSpaceHint"),
      )
    } else {
      nothing
    },
    if state.url.is_empty() || state.issued_role != state.role {
      nothing
    } else {
      div(class="document-share-output", [
        @text_field.view(
          state.url,
          _ => @rabbita.none,
          size=@text_field.Standard,
          id="document-share-url",
          read_only=true,
          attrs=Attrs::build().aria_label(@i18n.text(language, "share.url")),
        ),
        @copy.view(
          @i18n.text(language, "share.copy"),
          @copy.text(
            () => Some(state.url),
            @i18n.text(language, "share.copied"),
            @i18n.text(language, "share.copyError"),
            manual_input="document-share-url",
            dialog~,
          ),
          class="text-button",
        ),
      ])
    },
    if state.notice.is_empty() {
      nothing
    } else {
      p(
        class="document-share-notice",
        attrs=Attrs::build().role("status"),
        @i18n.text(language, state.notice),
      )
    },
    section(class="document-share-section", [
      @html.h3(@i18n.text(language, "share.links")),
      if state.details.links.is_empty() {
        p(@i18n.text(language, "share.noLinks"))
      } else {
        @html.ul(
          state.details.links.map(link => {
            @html.li(class="document-share-row", [
              div(class="document-share-item", [
                span(
                  class="document-share-role",
                  attrs=Attrs::build().data_set("role", link.role),
                  share_role(language, link.role),
                ),
                span(class="document-share-id", link.id[:8].to_owned()),
              ]),
              button(
                type_="button",
                class="danger-text-button",
                disabled=state.busy,
                on_click=emit(RemoveShare("links", link.id)),
                @i18n.text(language, "share.disable"),
              ),
            ])
          }),
        )
      },
    ]),
    section(class="document-share-section", [
      @html.h3(@i18n.text(language, "share.people")),
      if state.details.people.is_empty() {
        p(@i18n.text(language, "share.noPeople"))
      } else {
        @html.ul(
          state.details.people.map(person => {
            @html.li(class="document-share-row", [
              div(class="document-share-item", [
                @html.strong(person.name),
                span(
                  class="document-share-role",
                  attrs=Attrs::build().data_set("role", person.role),
                  share_role(language, person.role),
                ),
              ]),
              button(
                type_="button",
                class="danger-text-button",
                disabled=state.busy,
                on_click=emit(RemoveShare("people", person.id)),
                @i18n.text(language, "share.remove"),
              ),
            ])
          }),
        )
      },
    ]),
  ])
}
