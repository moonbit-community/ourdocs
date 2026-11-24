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
let space_leave_dialog_id = "space-leave-confirm"

///|
fn space_settings_component(
  user : User,
  id : String,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
  updated : @rabbita.Emit[Space],
) -> @rabbita.Val[@html.Html] {
  let (state, emit) = @rabbita.create_state_with_input(
    input=language,
    init=(emit, _) => {
      (
        SpaceSettingsState::{
          settings: None,
          name: "",
          description: "",
          icon: "",
          color: "auto",
          busy: false,
          error: "",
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
    update=(state, language, msg, emit) => {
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
                },
                if msg is SavedSpaceSettings(_) {
                  @rabbita.batch([
                    updated(next.space),
                    @cmd.custom_cmd(_ => refresh_space_controls()),
                    @toast.show(
                      "settings:space:" + id,
                      @i18n.text(language, "settings.saved"),
                      tone=Success,
                    ),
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
              error: "",
            },
            @rabbita.none,
          )
        SaveSpaceSettings if !state.busy =>
          (
            { ..state, busy: true, error: "", },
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
        ConfirmLeave if !state.busy && !state.leaving =>
          (
            { ..state, leaving: true, error: "", },
            @modal.show(
              space_leave_dialog_id,
              opener=space_leave_dialog_id + "-trigger",
            ),
          )
        CancelLeave if !state.busy && state.leaving =>
          ({ ..state, leaving: false, error: "", }, @rabbita.none)
        LeaveSpace if state.leaving && !state.busy =>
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
            return (
              { ..state, busy: false, leaving: false, },
              @rabbita.batch([@modal.close(space_leave_dialog_id), expired]),
            )
          }
          if response.status == 200 {
            ({ ..state, busy: false, leaving: false, }, @nav.load("/"))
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
    space_settings_page(language, id, "/settings", [
      if state.settings is Some(settings) {
        div(class="settings-content", [
          form(class="settings-form", on_submit=emit(SaveSpaceSettings), [
            section(class="settings-section", [
              h2(class="sr-only", @i18n.text(language, "settings.spaceGeneral")),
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
              button(
                id=space_leave_dialog_id + "-trigger",
                type_="button",
                class="danger-text-button",
                disabled=state.busy,
                attrs=Attrs::build()
                  .aria_haspopup("dialog")
                  .aria_controls(space_leave_dialog_id),
                on_click=emit(ConfirmLeave),
                @i18n.text(language, "settings.leaveSpace"),
              ),
              @modal.confirm(
                space_leave_dialog_id,
                @i18n.text(language, "settings.leaveSpace"),
                @i18n.text(language, "settings.leaveConfirm"),
                @i18n.text(language, "action.cancel"),
                @i18n.text(language, "settings.leaveSpace"),
                emit(CancelLeave),
                emit(LeaveSpace),
                busy=state.busy,
                error=if state.leaving {
                  error_banner(language, state.error)
                } else {
                  nothing
                },
              ),
            ])
          } else {
            nothing
          },
          if !state.leaving {
            error_banner(language, state.error)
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
