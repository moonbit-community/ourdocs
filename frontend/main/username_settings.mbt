///|
#derive(Eq)
struct UsernameSettings {
  editing : Bool
  busy : Bool
  draft : String
  password : String
  error : String
  updated : String?
}

///|
enum UsernameSettingsMsg {
  OpenUsername
  CancelUsername
  UsernameDraft(String)
  UsernamePassword(String)
  SaveUsername
  SavedUsername(Response)
}

///|
fn username_settings_component(
  user : User,
  profile : @rabbita.Val[AccountSettings],
  language : @rabbita.Val[String],
  renamed : @rabbita.Emit[String],
  expired : @rabbita.Cmd,
) -> @rabbita.Val[@html.Html] {
  let initial = UsernameSettings::{
    editing: false,
    busy: false,
    draft: "",
    password: "",
    error: "",
    updated: None,
  }
  let (state, emit) = @rabbita.create_state_with_input(
    input=language,
    init=(_, _) => (initial, @rabbita.none),
    update=(state, language, msg, emit) => {
      match msg {
        OpenUsername =>
          ({ ..state, editing: true, }, focus_settings_control("new-username"))
        CancelUsername if !state.busy =>
          (initial, focus_settings_control("edit-username"))
        UsernameDraft(draft) => ({ ..state, draft, error: "", }, @rabbita.none)
        UsernamePassword(password) =>
          ({ ..state, password, error: "", }, @rabbita.none)
        SaveUsername if !state.busy =>
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/account/username",
              "POST",
              { "username": state.draft, "current": state.password },
              emit.map(response => SavedUsername(response)),
              owner=user.id,
            ),
          )
        SavedUsername(response) => {
          if response.status == 401 {
            return (initial, expired)
          }
          if response.status == 200 &&
            response.data is { "username": String(name), .. } {
            return (
              { ..initial, updated: Some(name), },
              @rabbita.batch([
                renamed(name),
                focus_settings_control("current-username"),
                @toast.show(
                  "settings:username",
                  @i18n.text(language, "settings.usernameSaved"),
                  tone=Success,
                ),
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
  state.view3(profile, language, (state, profile, language) => {
    let username = state.updated.unwrap_or_else(() => {
      profile.username.unwrap_or(user.username)
    })
    let can_change = profile.can_change_username == Some(true) &&
      state.updated is None
    section(class="settings-section", [
      div(class="settings-identity-row", [
        div([
          h2(@i18n.text(language, "auth.username")),
          p(
            id="current-username",
            attrs=Attrs::build().tabindex(-1),
            "@" + username,
          ),
        ]),
        if can_change && !state.editing {
          button(
            id="edit-username",
            type_="button",
            class="secondary-button",
            on_click=emit(OpenUsername),
            @i18n.text(language, "settings.editUsername"),
          )
        } else {
          nothing
        },
      ]),
      if profile.can_change_username is Some(_) {
        p(
          id="username-change-help",
          class="settings-description",
          @i18n.text(
            language,
            if can_change {
              "settings.usernameChangeHint"
            } else {
              "settings.usernameChangedHint"
            },
          ),
        )
      } else {
        nothing
      },
      if state.editing {
        form(class="settings-form", on_submit=emit(SaveUsername), [
          setting_input(
            "new-username",
            @i18n.text(language, "settings.newUsername"),
            state.draft,
            emit.map(value => UsernameDraft(value)),
            required=true,
            disabled=state.busy,
            maxlength=32,
            attrs=Attrs::build()
              .aria_describedby("username-change-help")
              .spellcheck(false)
              .autocapitalize("none")
              .attribute("autocorrect", "off"),
          ),
          setting_input(
            "username-current-password",
            @i18n.text(language, "settings.currentPassword"),
            state.password,
            emit.map(value => UsernamePassword(value)),
            password=true,
            disabled=state.busy,
            autocomplete="current-password",
            maxlength=100,
          ),
          error_banner(language, state.error),
          div(class="settings-save-row settings-identity-actions", [
            button(
              type_="submit",
              class="primary-button",
              disabled=state.busy,
              @i18n.text(
                language,
                if state.busy {
                  "account.working"
                } else {
                  "settings.saveUsername"
                },
              ),
            ),
            button(
              type_="button",
              class="secondary-button",
              disabled=state.busy,
              on_click=emit(CancelUsername),
              @i18n.text(language, "action.cancel"),
            ),
          ]),
        ])
      } else {
        nothing
      },
    ])
  })
}
