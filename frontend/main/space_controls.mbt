///|
#derive(Eq, @json.FromJson)
struct SpaceChoice {
  space : Space
  role : String
  personal : Bool
  icon : String
  color : String
}

///|
#derive(Eq, @json.FromJson)
struct SpaceList {
  spaces : Array[SpaceChoice]
}

///|
#derive(Eq, @json.FromJson)
struct SpaceMember {
  id : String
  username : String
  display_name : String
  role : String
}

///|
#derive(Eq, @json.FromJson)
struct SpaceInvitation {
  id : String
  email : String
  status : String
  expires_at : Int64
}

///|
#derive(Eq, @json.FromJson)
struct SpaceMembers {
  members : Array[SpaceMember]
  can_invite : Bool
  invitations : Array[SpaceInvitation]
}

///|
#derive(Eq)
struct SpaceForm {
  name : String
  description : String
  email : String
  error : String
  busy : Bool
  request_id : String
  confirm_member : String
}

///|
enum SpaceFormMsg {
  InputSpace(String, String)
  SubmitSpace
  SpaceResponse(Response)
  InviteSpace
  InvitedSpace(Response)
  RevokeSpace(String)
  RevokedSpace(Response)
  AskRemoveMember(String)
  CancelRemoveMember
  RemoveMember(String)
  RemovedMember(Response)
}

///|
#derive(Eq)
struct SpaceMenu {
  choices : Array[SpaceChoice]
  loading : Bool
  saving : Bool
  error : String
  previous : Array[SpaceChoice]
}

///|
enum SpaceMenuMsg {
  LoadSpaces
  LoadedSpaces(Response)
  MoveSpace(String, String)
  SavedSpaceOrder(Response)
}

///|
fn space_avatar(
  space : Space,
  chosen_icon~ : String = "",
  chosen_color~ : String = "auto",
) -> @html.Html {
  let color = space.id
    .iter()
    .fold(init=0, (total, char) => (total + char.to_int()) % 6)
  let palette = ["blue", "green", "amber", "rose", "violet", "teal"]
  let color = palette.search_by(value => value == chosen_color).unwrap_or(color)
  span(
    class="space-avatar space-avatar-" + color.to_string(),
    attrs=Attrs::build().aria_hidden("true"),
    if !chosen_icon.is_empty() {
      chosen_icon
    } else {
      space.name
      .trim()
      .iter()
      .next()
      .map(char => char.to_string().to_upper())
      .unwrap_or("O")
    },
  )
}

///|
fn spaces_navigation(
  user : User,
  selected : @rabbita.Val[String],
  language : @rabbita.Val[String],
  session : @rabbita.Val[SessionState],
  expired : @rabbita.Cmd,
  load_trash~ : @rabbita.Cmd,
) -> @rabbita.Val[@html.Html] {
  let (state, emit) = @rabbita.create_state_with_input(
    input=language,
    init=(emit, _) => {
      (
        SpaceMenu::{
          choices: [],
          loading: true,
          saving: false,
          error: "",
          previous: [],
        },
        request(
          "/api/spaces",
          "GET",
          Json::null(),
          emit.map(response => LoadedSpaces(response)),
          owner=user.id,
        ),
      )
    },
    update=(state, language, msg, emit) => {
      match msg {
        LoadSpaces =>
          (
            { ..state, loading: true, error: "", },
            request(
              "/api/spaces",
              "GET",
              Json::null(),
              emit.map(response => LoadedSpaces(response)),
              owner=user.id,
            ),
          )
        LoadedSpaces(response) => {
          if response.status == 401 {
            return (state, expired)
          }
          if response.status == 200 {
            let list : SpaceList? = Some(@json.from_json(response.data)) catch {
              _ => None
            }
            if list is Some(list) {
              return (
                { ..state, choices: list.spaces, loading: false, error: "", },
                @rabbita.none,
              )
            }
          }
          (
            {
              ..state,
              loading: false,
              error: account_response_error(response),
            },
            @rabbita.none,
          )
        }
        MoveSpace("", "") =>
          (
            { ..state, loading: true, },
            request(
              "/api/spaces",
              "GET",
              Json::null(),
              emit.map(response => LoadedSpaces(response)),
              owner=user.id,
            ),
          )
        MoveSpace(id, before) if !state.saving => {
          guard state.choices.iter().find_first(choice => choice.space.id == id)
            is Some(moved) else {
            return (state, @rabbita.none)
          }
          let choices = []
          for choice in state.choices {
            if choice.space.id == before {
              choices.push(moved)
            }
            if choice.space.id != id {
              choices.push(choice)
            }
          }
          if before.is_empty() {
            choices.push(moved)
          }
          if choices.length() != state.choices.length() ||
            choices == state.choices {
            return (state, @rabbita.none)
          }
          (
            {
              ..state,
              choices,
              previous: state.choices,
              saving: true,
              error: "",
            },
            @rabbita.batch([
              request(
                "/api/spaces/order",
                "PUT",
                { "spaces": Json(choices.map(choice => choice.space.id)) },
                emit.map(response => SavedSpaceOrder(response)),
                owner=user.id,
              ),
              @cmd.custom_cmd(
                _ => settle_space_reorder(id),
                kind=@cmd.after_render,
              ),
            ]),
          )
        }
        SavedSpaceOrder(response) => {
          if response.status == 401 {
            return ({ ..state, saving: false, }, expired)
          }
          if response.status == 200 {
            (
              { ..state, saving: false, previous: [], },
              @toast.show(
                "spaces:order",
                @i18n.text(language, "spaces.orderSaved"),
                tone=Success,
              ),
            )
          } else {
            (
              {
                ..state,
                choices: state.previous,
                previous: [],
                saving: false,
                error: "spaceOrderSave",
              },
              @rabbita.none,
            )
          }
        }
        _ => (state, @rabbita.none)
      }
    },
    subscriptions=(_, _, emit) => {
      @sub.custom_sub(
        "space-menu:" + user.id,
        Local,
        SpaceMenuBinding(emit),
        @sub.SubLoader(load_space_menu),
      )
    },
  )
  state.view4(selected, language, session, (state, selected, language, session) => {
    let current = state.choices
      .iter()
      .find_first(choice => encoded(choice.space.id) == selected)
    let current_space = current
      .map(choice => choice.space)
      .unwrap_or({ id: selected, name: "ourdocs", description: "", })
    let rows : Map[String, @html.Html] = Map([])
    for choice in state.choices {
      let active = encoded(choice.space.id) == selected
      rows[choice.space.id] = div(
        class="space-option-row",
        attrs=Attrs::build()
          .attribute("data-space-id", choice.space.id)
          .attribute("data-sort-id", choice.space.id),
        [
          button(
            type_="button",
            class="space-reorder-grip",
            disabled=state.choices.length() < 2,
            attrs=Attrs::build()
              .aria_label(
                @i18n.text(language, "spaces.reorder", params={
                  "name": choice.space.name,
                }),
              )
              .attribute("data-sort-handle", "")
              .aria_describedby("space-reorder-help")
              .aria_disabled(state.saving.to_string())
              .data_set("tooltip", @i18n.text(language, "spaces.reorderHint")),
            icon("grip"),
          ),
          a(
            class="space-option",
            href="/spaces/" + encoded(choice.space.id),
            attrs=Attrs::build().aria_current(
              if active {
                "true"
              } else {
                "false"
              },
            ),
            [
              space_avatar(
                choice.space,
                chosen_icon=choice.icon,
                chosen_color=choice.color,
              ),
              span(class="space-option-text", [
                @html.strong(choice.space.name),
                span(
                  class="space-option-caption",
                  @i18n.text(
                    language,
                    if choice.personal {
                      "spaces.personal"
                    } else {
                      "navigation.sharedWorkspace"
                    },
                  ),
                ),
              ]),
              if active {
                span(class="space-option-check", icon("check"))
              } else {
                nothing
              },
            ],
          ),
        ],
      )
    }
    div(class="spaces-navigation", [
      button(
        id="space-switcher",
        type_="button",
        class="space-switcher",
        attrs=Attrs::build()
          .attribute("commandfor", "space-switcher-panel")
          .attribute("command", "toggle-popover")
          .aria_controls("space-switcher-panel")
          .aria_label(@i18n.text(language, "spaces.switch"))
          .data_set("tooltip", current_space.name),
        [
          space_avatar(
            current_space,
            chosen_icon=current.map(choice => choice.icon).unwrap_or(""),
            chosen_color=current.map(choice => choice.color).unwrap_or("auto"),
          ),
          span(class="space-trigger-name", current_space.name),
          icon("chevron-down"),
        ],
      ),
      div(
        id="space-switcher-panel",
        class="space-switcher-panel",
        attrs=Attrs::build()
          .popover("auto")
          .aria_label(@i18n.text(language, "spaces.switch")),
        [
          div(class="space-menu-account", [
            span(session.user.unwrap_or(user).display_name),
            span(class="space-menu-username", "@" + user.username),
          ]),
          div(
            id="space-options",
            class="space-options",
            attrs=Attrs::build()
              .aria_label(@i18n.text(language, "spaces.switch"))
              .attribute("data-sort-scope", "spaces")
              .aria_busy(state.saving.to_string()),
            rows,
          ),
          if state.loading {
            p(
              class="space-menu-status",
              attrs=Attrs::build().role("status"),
              @i18n.text(language, "loading.workspace"),
            )
          } else {
            nothing
          },
          if !state.error.is_empty() {
            div(class="space-menu-error", [
              error_banner(language, state.error),
              if state.choices.is_empty() {
                button(
                  type_="button",
                  class="text-button",
                  on_click=emit(LoadSpaces),
                  @i18n.text(language, "action.retry"),
                )
              } else {
                nothing
              },
            ])
          } else {
            nothing
          },
          p(
            id="space-reorder-help",
            class="sr-only",
            @i18n.text(language, "spaces.reorderHint"),
          ),
          div(class="space-menu-actions", [
            a(
              class="space-menu-action",
              href="/spaces/" + selected + "/settings",
              [icon("settings"), span(@i18n.text(language, "settings.space"))],
            ),
            a(class="space-menu-action", href="/spaces/new", [
              icon("plus"),
              span(@i18n.text(language, "spaces.create")),
            ]),
            a(
              class="space-menu-action",
              href="/spaces/" + selected + "/members",
              [icon("users"), span(@i18n.text(language, "spaces.members"))],
            ),
            a(
              class="space-menu-action",
              href="/spaces/" + selected + "/trash",
              attrs=Attrs::build().on_click(_ => load_trash),
              [icon("trash"), span(@i18n.text(language, "documents.trash"))],
            ),
          ]),
        ],
      ),
    ])
  })
}

///|
fn create_space_component(
  user : User,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
) -> @rabbita.Val[@html.Html] {
  let (state, emit) = @rabbita.create_state_with_init(
    init=_ => {
      (
        SpaceForm::{
          name: "",
          description: "",
          email: "",
          error: "",
          busy: false,
          request_id: document_request_id(),
          confirm_member: "",
        },
        @rabbita.none,
      )
    },
    update=(state, msg, emit) => {
      match msg {
        InputSpace("name", name) => ({ ..state, name, }, @rabbita.none)
        InputSpace("description", description) =>
          ({ ..state, description, }, @rabbita.none)
        SubmitSpace if !state.busy =>
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/spaces",
              "POST",
              {
                "name": state.name,
                "description": state.description,
                "request_id": state.request_id,
              },
              emit.map(response => SpaceResponse(response)),
              owner=user.id,
            ),
          )
        SpaceResponse(response) => {
          if response.status == 401 {
            return ({ ..state, busy: false, }, expired)
          }
          if response.status == 201 {
            let space : Space? = Some(@json.from_json(response.data)) catch {
              _ => None
            }
            if space is Some(space) {
              return (
                { ..state, busy: false, },
                @nav.push_url("/spaces/" + encoded(space.id)),
              )
            }
          }
          (
            { ..state, busy: false, error: account_response_error(response), },
            @rabbita.none,
          )
        }
        _ => (state, @rabbita.none)
      }
    },
  )
  state.view2(language, (state, language) => {
    section(class="workspace-content space-settings", [
      h1(@i18n.text(language, "spaces.create")),
      p(class="panel-description", @i18n.text(language, "spaces.createHint")),
      form(class="space-form", on_submit=emit(SubmitSpace), [
        label(for_="space-name", @i18n.text(language, "spaces.name")),
        @text_field.view(
          state.name,
          emit.map(value => InputSpace("name", value)),
          size=@text_field.Standard,
          id="space-name",
          name="name",
          required=true,
          maxlength=80,
          auto_complete="organization",
        ),
        label(
          for_="space-description",
          @i18n.text(language, "spaces.description"),
        ),
        @html.textarea(
          id="space-description",
          name="description",
          value=state.description,
          maxlength=500,
          rows=3,
          on_input=emit.map(value => InputSpace("description", value)),
          nothing,
        ),
        error_banner(language, state.error),
        button(
          type_="submit",
          class="primary-button",
          disabled=state.busy,
          @i18n.text(
            language,
            if state.busy {
              "account.working"
            } else {
              "spaces.create"
            },
          ),
        ),
      ]),
    ])
  })
}

///|
let remove_member_dialog_id = "space-remove-member-confirm"

///|
fn space_members_component(
  user : User,
  id : String,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
) -> @rabbita.Val[@html.Html] {
  let (members, refresh) = resource_component(
    "/api/spaces/" + id + "/members",
    expired,
    owner=user.id,
  )
  let (state, emit) = @rabbita.create_state_with_input(
    input=language,
    init=(_, _) => {
      (
        SpaceForm::{
          name: "",
          description: "",
          email: "",
          error: "",
          busy: false,
          request_id: "",
          confirm_member: "",
        },
        @rabbita.none,
      )
    },
    update=(state, language, msg, emit) => {
      match msg {
        InputSpace("email", email) => ({ ..state, email, }, @rabbita.none)
        InviteSpace if !state.busy =>
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/spaces/" + id + "/invitations",
              "POST",
              { "email": state.email },
              emit.map(response => InvitedSpace(response)),
              owner=user.id,
            ),
          )
        RevokeSpace(invitation) if !state.busy =>
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/spaces/" +
              id +
              "/invitations/" +
              encoded(invitation) +
              "/revoke",
              "POST",
              Json::null(),
              emit.map(response => RevokedSpace(response)),
              owner=user.id,
            ),
          )
        AskRemoveMember(member_id) if !state.busy &&
          state.confirm_member.is_empty() =>
          (
            { ..state, confirm_member: member_id, error: "", },
            @modal.show(
              remove_member_dialog_id,
              opener=remove_member_dialog_id + "-" + member_id,
            ),
          )
        CancelRemoveMember if !state.busy && !state.confirm_member.is_empty() =>
          ({ ..state, confirm_member: "", error: "", }, @rabbita.none)
        RemoveMember(member_id) if !state.busy &&
          !member_id.is_empty() &&
          state.confirm_member == member_id =>
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/spaces/" + id + "/members/" + encoded(member_id),
              "DELETE",
              Json::null(),
              emit.map(response => RemovedMember(response)),
              owner=user.id,
            ),
          )
        InvitedSpace(response)
        | RevokedSpace(response)
        | RemovedMember(response) => {
          if response.status == 401 {
            return (
              { ..state, busy: false, confirm_member: "", },
              @rabbita.batch([@modal.close(remove_member_dialog_id), expired]),
            )
          }
          if response.status == 202 || response.status == 204 {
            return (
              { ..state, busy: false, error: "", confirm_member: "", },
              @rabbita.batch([
                if msg is RemovedMember(_) {
                  @modal.close(remove_member_dialog_id)
                } else {
                  @rabbita.none
                },
                refresh(Refresh),
                if response.status == 202 {
                  @toast.show(
                    "spaces:invite:" + id,
                    @i18n.text(language, "spaces.inviteSent"),
                    tone=Success,
                  )
                } else {
                  @rabbita.none
                },
              ]),
            )
          }
          (
            { ..state, busy: false, error: account_response_error(response), },
            @rabbita.none,
          )
        }
        _ => (state, @rabbita.none)
      }
    },
  )
  members.view3(state, language, (
    members : LoadState[SpaceMembers],
    state,
    language,
  ) => {
    let name = match members {
      Ready(data) =>
        data.members
        .iter()
        .find_first(person => person.id == state.confirm_member)
        .map(person => person.display_name)
        .unwrap_or("")
      _ => ""
    }
    space_settings_page(language, id, "/members", [
      @modal.confirm(
        remove_member_dialog_id,
        @i18n.text(language, "settings.removeMember"),
        @i18n.text(language, "settings.removeConfirm", params={ "name": name }),
        @i18n.text(language, "action.cancel"),
        @i18n.text(language, "settings.removeMember"),
        emit(CancelRemoveMember),
        emit(RemoveMember(state.confirm_member)),
        busy=state.busy,
        error=if !state.confirm_member.is_empty() {
          error_banner(language, state.error)
        } else {
          nothing
        },
        fallback_focus="workspace-main",
      ),
      match members {
        Pending => loading_view(language, false)
        Unavailable(error) => failure_view(language, error, refresh(Refresh))
        Ready(data) =>
          div(class="settings-content", [
            section(class="settings-section", [
              h2(@i18n.text(language, "spaces.members")),
              p(
                class="settings-description",
                @i18n.text(language, "spaces.membersHint"),
              ),
              div(
                class="space-member-list",
                data.members.map(person => {
                  div(class="space-member-row", [
                    div([
                      @html.strong(person.display_name),
                      p("@" + person.username),
                    ]),
                    div(class="space-member-actions", [
                      span(
                        class="space-role",
                        @i18n.text(language, "spaces.role." + person.role),
                      ),
                      if data.can_invite && person.id != user.id {
                        button(
                          id=remove_member_dialog_id + "-" + person.id,
                          type_="button",
                          class="danger-text-button",
                          disabled=state.busy,
                          attrs=Attrs::build()
                            .aria_haspopup("dialog")
                            .aria_controls(remove_member_dialog_id),
                          on_click=emit(AskRemoveMember(person.id)),
                          @i18n.text(language, "settings.removeMember"),
                        )
                      } else {
                        nothing
                      },
                    ]),
                  ])
                }),
              ),
            ]),
            if data.can_invite {
              div([
                section(class="settings-section", [
                  h2(@i18n.text(language, "spaces.invite")),
                  form(class="settings-form", on_submit=emit(InviteSpace), [
                    div(class="settings-field", [
                      label(
                        for_="invite-email",
                        @i18n.text(language, "account.email"),
                      ),
                      @text_field.view(
                        state.email,
                        emit.map(value => InputSpace("email", value)),
                        size=@text_field.Standard,
                        id="invite-email",
                        name="email",
                        input_type=Email,
                        auto_complete="email",
                        required=true,
                        maxlength=254,
                      ),
                    ]),
                    div(
                      class="settings-save-row",
                      button(
                        type_="submit",
                        class="primary-button",
                        disabled=state.busy,
                        @i18n.text(
                          language,
                          if state.busy {
                            "account.working"
                          } else {
                            "spaces.sendInvite"
                          },
                        ),
                      ),
                    ),
                    if state.confirm_member.is_empty() {
                      error_banner(language, state.error)
                    } else {
                      nothing
                    },
                  ]),
                ]),
                section(class="settings-section", [
                  h2(@i18n.text(language, "spaces.invitations")),
                  div(
                    class="space-invitation-list",
                    data.invitations.map(invitation => {
                      div(class="space-member-row", [
                        div([
                          span(invitation.email),
                          p(
                            @i18n.text(
                              language,
                              "spaces.invitation." + invitation.status,
                            ),
                          ),
                        ]),
                        if invitation.status == "pending" {
                          button(
                            class="text-button",
                            disabled=state.busy,
                            on_click=emit(RevokeSpace(invitation.id)),
                            @i18n.text(language, "spaces.revoke"),
                          )
                        } else {
                          nothing
                        },
                      ])
                    }),
                  ),
                ]),
              ])
            } else {
              p(
                class="settings-description",
                @i18n.text(language, "spaces.ownerInviteHint"),
              )
            },
          ])
      },
    ])
  })
}

///|
fn invitation_component(
  user : User,
  code : String,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
) -> @rabbita.Val[@html.Html] {
  // The signed-in route now owns this invitation. Do not keep redirecting later
  // sign-ins to a declined, expired, or wrong-account invitation.
  clear_pending_invitation()
  let (space, _) = resource_component(
    "/api/invitations/" + encoded(code),
    expired,
    owner=user.id,
  )
  let (state, emit) = @rabbita.create_state_with_init(
    init=_ => ((false, ""), @rabbita.none),
    update=(state, msg : Response?, emit) => {
      match msg {
        None if !state.0 =>
          (
            (true, ""),
            request(
              "/api/invitations/" + encoded(code) + "/accept",
              "POST",
              Json::null(),
              emit.map(response => Some(response)),
              owner=user.id,
            ),
          )
        Some(response) => {
          if response.status == 401 {
            return ((false, "session"), expired)
          }
          if response.status == 200 {
            let space : Space? = Some(@json.from_json(response.data)) catch {
              _ => None
            }
            if space is Some(space) {
              clear_pending_invitation()
              return (
                (false, ""),
                @nav.push_url("/spaces/" + encoded(space.id)),
              )
            }
          }
          ((false, account_response_error(response)), @rabbita.none)
        }
        _ => (state, @rabbita.none)
      }
    },
  )
  space.view3(state, language, (space : LoadState[Space], state, language) => {
    section(class="workspace-content space-settings", [
      h1(@i18n.text(language, "spaces.joinTitle")),
      match space {
        Pending => loading_view(language, false)
        Unavailable(_) =>
          div([
            p(
              class="panel-description",
              @i18n.text(language, "spaces.invitationUnavailable"),
            ),
            a(href="/login", @i18n.text(language, "account.backToLogin")),
          ])
        Ready(space) =>
          div([
            h2(space.name),
            p(class="panel-description", space.description),
            p(@i18n.text(language, "spaces.joinHint")),
            error_banner(language, state.1),
            button(
              class="primary-button",
              disabled=state.0,
              on_click=emit(None),
              @i18n.text(
                language,
                if state.0 {
                  "account.working"
                } else {
                  "spaces.accept"
                },
              ),
            ),
          ])
      },
    ])
  })
}
