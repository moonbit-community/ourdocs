///|
#derive(Eq, @json.FromJson)
struct SpaceSettings {
  space : Space
  icon : String
  color : String
  owner_id : String
  can_manage : Bool
  personal : Bool
}

///|
#derive(Eq)
struct SpaceSettingsState {
  settings : SpaceSettings?
  name : String
  description : String
  icon : String
  color : String
  busy : Bool
  error : String
  saved : Bool
  leaving : Bool
}

///|
enum SpaceSettingsMsg {
  LoadedSpaceSettings(Response)
  SpaceSettingField(String, String)
  SaveSpaceSettings
  SavedSpaceSettings(Response)
  ConfirmLeave
  CancelLeave
  LeaveSpace
  LeftSpace(Response)
}

///|
fn space_settings_component(
  user : User,
  id : String,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
  updated : @rabbita.Emit[Space],
) -> @rabbita.Val[@html.Html] {
  let (state, emit) = @rabbita.create_state_with_init(
    init=emit => {
      (
        SpaceSettingsState::{
          settings: None,
          name: "",
          description: "",
          icon: "",
          color: "auto",
          busy: false,
          error: "",
          saved: false,
          leaving: false,
        },
        request(
          "/api/spaces/" + id + "/settings",
          "GET",
          Json::null(),
          emit.map(response => LoadedSpaceSettings(response)),
          owner=user.id,
        ),
      )
    },
    update=(state, msg, emit) => {
      match msg {
        LoadedSpaceSettings(response) | SavedSpaceSettings(response) => {
          if response.status == 401 {
            return ({ ..state, busy: false, }, expired)
          }
          if response.status == 200 {
            let next : SpaceSettings? = Some(@json.from_json(response.data)) catch {
              _ => None
            }
            if next is Some(next) {
              return (
                {
                  ..state,
                  settings: Some(next),
                  name: next.space.name,
                  description: next.space.description,
                  icon: next.icon,
                  color: next.color,
                  busy: false,
                  error: "",
                  saved: msg is SavedSpaceSettings(_),
                },
                if msg is SavedSpaceSettings(_) {
                  @rabbita.batch([
                    updated(next.space),
                    @cmd.custom_cmd(_ => refresh_space_controls()),
                  ])
                } else {
                  @rabbita.none
                },
              )
            }
          }
          (
            { ..state, busy: false, error: account_response_error(response), },
            @rabbita.none,
          )
        }
        SpaceSettingField(field, value) =>
          (
            {
              ..state,
              name: if field == "name" {
                value
              } else {
                state.name
              },
              description: if field == "description" {
                value
              } else {
                state.description
              },
              icon: if field == "icon" {
                value
              } else {
                state.icon
              },
              color: if field == "color" {
                value
              } else {
                state.color
              },
              saved: false,
              error: "",
            },
            @rabbita.none,
          )
        SaveSpaceSettings if !state.busy =>
          (
            { ..state, busy: true, error: "", saved: false, },
            request(
              "/api/spaces/" + id + "/settings",
              "PUT",
              {
                "name": state.name,
                "description": state.description,
                "icon": state.icon,
                "color": state.color,
              },
              emit.map(response => SavedSpaceSettings(response)),
              owner=user.id,
            ),
          )
        ConfirmLeave => ({ ..state, leaving: true, }, @rabbita.none)
        CancelLeave => ({ ..state, leaving: false, }, @rabbita.none)
        LeaveSpace if !state.busy =>
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/spaces/" + id + "/leave",
              "POST",
              Json::null(),
              emit.map(response => LeftSpace(response)),
              owner=user.id,
            ),
          )
        LeftSpace(response) => {
          if response.status == 401 {
            return ({ ..state, busy: false, }, expired)
          }
          if response.status == 200 {
            ({ ..state, busy: false, }, @nav.load("/"))
          } else {
            (
              { ..state, busy: false, error: account_response_error(response), },
              @rabbita.none,
            )
          }
        }
        _ => (state, @rabbita.none)
      }
    },
  )
  state.view2(language, (state, language) => {
    section(class="workspace-content settings-page", [
      h1(@i18n.text(language, "settings.space")),
      p(class="settings-intro", @i18n.text(language, "settings.spaceHint")),
      settings_navigation(language, "/spaces/" + id + "/settings", space_id=id),
      if state.settings is Some(settings) {
        div(class="settings-content", [
          form(class="settings-form", on_submit=emit(SaveSpaceSettings), [
            section(class="settings-section", [
              h2(@i18n.text(language, "settings.spaceGeneral")),
              if !settings.can_manage {
                p(
                  class="settings-description",
                  @i18n.text(language, "settings.ownerOnly"),
                )
              } else {
                nothing
              },
              div(class="settings-field", [
                label(
                  class="settings-field-label",
                  @i18n.text(language, "settings.spaceIcon"),
                ),
                div(
                  class="space-icon-options",
                  attrs=Attrs::build()
                    .role("group")
                    .aria_label(@i18n.text(language, "settings.spaceIcon")),
                  [
                    for
                      value in [
                        "", "📚", "🌱", "💡", "🎨", "🚀", "🏠", "📝",
                        "🧩",
                      ] => {
                      button(
                        type_="button",
                        class="space-icon-option",
                        disabled=!settings.can_manage,
                        attrs=Attrs::build()
                          .aria_pressed((state.icon == value).to_string())
                          .aria_label(
                            if value.is_empty() {
                              @i18n.text(language, "settings.defaultIcon")
                            } else {
                              value
                            },
                          ),
                        on_click=emit(SpaceSettingField("icon", value)),
                        if value.is_empty() {
                          icon("folder")
                        } else {
                          text(value)
                        },
                      )
                    }
                  ],
                ),
              ]),
              setting_input(
                "settings-space-name",
                @i18n.text(language, "spaces.name"),
                state.name,
                emit.map(value => SpaceSettingField("name", value)),
                read_only=!settings.can_manage,
              ),
              div(class="settings-field", [
                label(
                  for_="settings-space-description",
                  @i18n.text(language, "spaces.description"),
                ),
                @html.textarea(
                  id="settings-space-description",
                  value=state.description,
                  rows=3,
                  maxlength=500,
                  read_only=!settings.can_manage,
                  on_input=emit.map(value => {
                    SpaceSettingField("description", value)
                  }),
                  nothing,
                ),
              ]),
              div(class="settings-field", [
                label(
                  class="settings-field-label",
                  @i18n.text(language, "settings.spaceColor"),
                ),
                div(
                  class="space-color-options",
                  attrs=Attrs::build()
                    .role("group")
                    .aria_label(@i18n.text(language, "settings.spaceColor")),
                  [
                    for
                      color in [
                        "auto", "blue", "green", "amber", "rose", "violet", "teal",
                      ] => {
                      button(
                        type_="button",
                        class="space-color-option space-color-" + color,
                        disabled=!settings.can_manage,
                        attrs=Attrs::build()
                          .aria_label(
                            @i18n.text(language, "settings.color." + color),
                          )
                          .aria_pressed((state.color == color).to_string()),
                        on_click=emit(SpaceSettingField("color", color)),
                        if state.color == color {
                          icon("check")
                        } else {
                          nothing
                        },
                      )
                    }
                  ],
                ),
              ]),
              if settings.personal {
                p(
                  class="settings-description",
                  @i18n.text(language, "settings.personalSpaceHint"),
                )
              } else {
                nothing
              },
            ]),
            if settings.can_manage {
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
                      "settings.save"
                    },
                  ),
                ),
              )
            } else {
              nothing
            },
          ]),
          section(class="settings-section", [
            h2(@i18n.text(language, "spaces.members")),
            p(
              class="settings-description",
              @i18n.text(language, "spaces.membersHint"),
            ),
            a(
              class="secondary-button",
              href="/spaces/" + id + "/members",
              @i18n.text(language, "settings.manageMembers"),
            ),
          ]),
          if !settings.can_manage {
            section(class="settings-section", [
              h2(@i18n.text(language, "settings.leaveSpace")),
              p(
                class="settings-description",
                @i18n.text(language, "settings.leaveHint"),
              ),
              if state.leaving {
                div(class="settings-confirm", [
                  p(@i18n.text(language, "settings.leaveConfirm")),
                  div([
                    button(
                      type_="button",
                      class="danger-button",
                      disabled=state.busy,
                      on_click=emit(LeaveSpace),
                      @i18n.text(language, "settings.leaveSpace"),
                    ),
                    button(
                      type_="button",
                      class="secondary-button",
                      on_click=emit(CancelLeave),
                      @i18n.text(language, "action.cancel"),
                    ),
                  ]),
                ])
              } else {
                button(
                  type_="button",
                  class="danger-text-button",
                  on_click=emit(ConfirmLeave),
                  @i18n.text(language, "settings.leaveSpace"),
                )
              },
            ])
          } else {
            nothing
          },
          error_banner(language, state.error),
          if state.saved {
            p(
              class="form-success",
              attrs=Attrs::build().role("status"),
              @i18n.text(language, "settings.saved"),
            )
          } else {
            nothing
          },
        ])
      } else if state.error.is_empty() {
        loading_view(language, false)
      } else {
        error_banner(language, state.error)
      },
    ])
  })
}

///|
extern "js" fn refresh_space_controls() -> Unit =
  #|()=>document.dispatchEvent(new Event('ourdocs:spaces-changed'))
