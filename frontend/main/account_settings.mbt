///|
#derive(Eq)
struct PersonalSettingsState {
  profile : AccountSettings
  loading : Bool
  busy : Bool
  error : String
  current_password : String
  password : String
  confirm_password : String
  query : String
  avatar_preview : String
  sessions : Int32
}

///|
enum PersonalSettingsMsg {
  LoadedProfile(Response)
  PersonalField(String, String)
  SetMissedMentionEmail(Bool)
  SavePersonal
  SavedPersonal(Response)
  ChangePassword
  ChangedPassword(Response)
  LoadedSessions(Response)
  RevokeSessions
  RevokedSessions(Response)
  PickedAvatar(String)
  UploadAvatar
  AvatarResponse(Response)
  RemoveAvatar
  SyncQuickPreferences(String, String)
}

///|
fn personal_settings_component(
  user : User,
  path : String,
  language : @rabbita.Val[String],
  apply : @rabbita.Emit[AccountSettings],
  renamed : @rabbita.Emit[String],
  expired : @rabbita.Cmd,
  open_limit : @rabbita.Val[Int32],
  change_open_limit : @rabbita.Emit[OpenDocumentMsg],
) -> @rabbita.Val[@html.Html] {
  let (state, emit) = @rabbita.create_state_with_input(
    input=language,
    init=(emit, _) => {
      (
        PersonalSettingsState::{
          profile: AccountSettings::initial(user),
          loading: true,
          busy: false,
          error: "",
          current_password: "",
          password: "",
          confirm_password: "",
          query: "",
          avatar_preview: "",
          sessions: 1,
        },
        @rabbita.batch([
          request(
            "/api/account/settings",
            "GET",
            Json::null(),
            emit.map(response => LoadedProfile(response)),
            owner=user.id,
          ),
          request(
            "/api/account/sessions",
            "GET",
            Json::null(),
            emit.map(response => LoadedSessions(response)),
            owner=user.id,
          ),
        ]),
      )
    },
    update=(state, language, msg, emit) => {
      match msg {
        LoadedProfile(response)
        | SavedPersonal(response)
        | AvatarResponse(response) => {
          if response.status == 401 {
            return ({ ..state, busy: false, }, expired)
          }
          if response.status == 200 {
            let next : AccountSettings? = Some(@json.from_json(response.data)) catch {
              _ => None
            }
            if next is Some(next) {
              return (
                {
                  ..state,
                  profile: next,
                  loading: false,
                  busy: false,
                  error: "",
                  avatar_preview: "",
                },
                @rabbita.batch([
                  apply(next),
                  match msg {
                    SavedPersonal(_) =>
                      @toast.show(
                        "settings:personal",
                        @i18n.text(next.language, "settings.saved"),
                        tone=Success,
                      )
                    AvatarResponse(_) =>
                      @toast.show(
                        "settings:avatar",
                        @i18n.text(language, "settings.avatarUpdated"),
                        tone=Success,
                      )
                    _ => @rabbita.none
                  },
                ]),
              )
            }
          }
          (
            {
              ..state,
              loading: false,
              busy: false,
              error: account_response_error(response),
            },
            @rabbita.none,
          )
        }
        SyncQuickPreferences(language, appearance) =>
          (
            { ..state, profile: { ..state.profile, language, appearance, }, },
            @rabbita.none,
          )
        PersonalField(field, value) => {
          let profile = match field {
            "name" => { ..state.profile, display_name: value, }
            "bio" => { ..state.profile, bio: value, }
            "language" => { ..state.profile, language: value, }
            "timezone" => { ..state.profile, timezone: value, }
            "appearance" => { ..state.profile, appearance: value, }
            _ => state.profile
          }
          (
            {
              ..state,
              profile,
              error: "",
              query: if field == "query" {
                value
              } else {
                state.query
              },
              current_password: if field == "current" {
                value
              } else {
                state.current_password
              },
              password: if field == "password" {
                value
              } else {
                state.password
              },
              confirm_password: if field == "confirm" {
                value
              } else {
                state.confirm_password
              },
            },
            @rabbita.none,
          )
        }
        SetMissedMentionEmail(enabled) =>
          (
            {
              ..state,
              profile: { ..state.profile, email_missed_mentions: enabled, },
              error: "",
            },
            @rabbita.none,
          )
        SavePersonal if !state.busy =>
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/account/settings",
              "PUT",
              @json.ToJson::to_json(state.profile),
              emit.map(response => SavedPersonal(response)),
              owner=user.id,
            ),
          )
        ChangePassword if !state.busy => {
          if state.password != state.confirm_password {
            return ({ ..state, error: "passwordMismatch", }, @rabbita.none)
          }
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/account/password",
              "POST",
              { "current": state.current_password, "password": state.password },
              emit.map(response => ChangedPassword(response)),
              owner=user.id,
            ),
          )
        }
        ChangedPassword(response) => {
          if response.status == 401 {
            return ({ ..state, busy: false, }, expired)
          }
          if response.status == 200 {
            (
              {
                ..state,
                busy: false,
                current_password: "",
                password: "",
                confirm_password: "",
                error: "",
                sessions: 1,
              },
              @toast.show(
                "settings:password",
                @i18n.text(language, "settings.passwordChanged"),
                tone=Success,
              ),
            )
          } else {
            (
              { ..state, busy: false, error: account_response_error(response), },
              @rabbita.none,
            )
          }
        }
        RevokeSessions if !state.busy =>
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/account/sessions/revoke",
              "POST",
              Json::null(),
              emit.map(response => RevokedSessions(response)),
              owner=user.id,
            ),
          )
        LoadedSessions(response) | RevokedSessions(response) => {
          if response.status == 401 {
            return ({ ..state, busy: false, }, expired)
          }
          let revoked = msg is RevokedSessions(_)
          let busy = state.busy && !revoked
          if response.status == 200 &&
            response.data is { "count": Number(count, ..), .. } {
            (
              { ..state, busy, sessions: count.to_int(), },
              if revoked {
                @toast.show(
                  "settings:sessions",
                  @i18n.text(language, "settings.sessionsRevoked"),
                  tone=Success,
                )
              } else {
                @rabbita.none
              },
            )
          } else {
            (
              { ..state, busy, error: account_response_error(response), },
              @rabbita.none,
            )
          }
        }
        PickedAvatar(data) =>
          if data.has_prefix("data:image/png;base64,") {
            ({ ..state, avatar_preview: data, error: "", }, @rabbita.none)
          } else {
            ({ ..state, error: "account.invalid.avatar", }, @rabbita.none)
          }
        UploadAvatar if !state.busy && !state.avatar_preview.is_empty() =>
          (
            { ..state, busy: true, error: "", },
            @rabbita.perform(response => emit(AvatarResponse(response)), () => {
              @json.from_json(
                @json.parse(upload_avatar(user.id, state.avatar_preview).wait()),
              ) catch {
                _ => { status: 0, data: Json::null(), }
              }
            }),
          )
        RemoveAvatar if !state.busy =>
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/account/avatar",
              "DELETE",
              Json::null(),
              emit.map(response => AvatarResponse(response)),
              owner=user.id,
            ),
          )
        _ => (state, @rabbita.none)
      }
    },
    subscriptions=(_, _, emit) => {
      @sub.custom_sub(
        "settings-ui",
        Local,
        SettingsBinding(
          emit.map(value => PickedAvatar(value)),
          emit.map(value => SyncQuickPreferences(value.0, value.1)),
        ),
        @sub.SubLoader(load_settings_ui),
      )
    },
  )
  let identity = if path == "/settings/profile" {
    username_settings_component(
      user,
      state.map(state => state.profile),
      language,
      renamed,
      expired,
    )
  } else if path == "/settings/security" {
    email_settings_component(user, language, expired)
  } else {
    @rabbita.Val::constant(nothing)
  }
  state.view4(language, identity, open_limit, (
    state,
    language,
    identity,
    open_limit,
  ) => {
    let profile = state.profile
    section(class="workspace-content settings-page", [
      h1(@i18n.text(language, "settings.personal")),
      p(class="settings-intro", @i18n.text(language, "settings.personalHint")),
      settings_navigation(language, path),
      if state.loading {
        loading_view(language, false)
      } else {
        div(class="settings-content", [
          if path == "/settings/security" {
            div([
              identity,
              section(class="settings-section", [
                h2(@i18n.text(language, "settings.password")),
                p(
                  class="settings-description",
                  @i18n.text(language, "settings.passwordHint"),
                ),
                form(class="settings-form", on_submit=emit(ChangePassword), [
                  setting_input(
                    "current-password",
                    @i18n.text(language, "settings.currentPassword"),
                    state.current_password,
                    emit.map(value => PersonalField("current", value)),
                    password=true,
                    autocomplete="current-password",
                    maxlength=100,
                  ),
                  setting_input(
                    "new-password",
                    @i18n.text(language, "account.newPassword"),
                    state.password,
                    emit.map(value => PersonalField("password", value)),
                    password=true,
                    autocomplete="new-password",
                    maxlength=100,
                  ),
                  setting_input(
                    "confirm-password",
                    @i18n.text(language, "settings.confirmPassword"),
                    state.confirm_password,
                    emit.map(value => PersonalField("confirm", value)),
                    password=true,
                    autocomplete="new-password",
                    maxlength=100,
                  ),
                  div(
                    class="settings-save-row",
                    button(
                      type_="submit",
                      class="primary-button",
                      disabled=state.busy,
                      @i18n.text(language, "settings.changePassword"),
                    ),
                  ),
                ]),
              ]),
              section(class="settings-section settings-session-section", [
                div([
                  h2(@i18n.text(language, "settings.sessions")),
                  p(
                    class="settings-description",
                    @i18n.text(language, "settings.sessionCount", params={
                      "count": state.sessions.to_string(),
                    }),
                  ),
                ]),
                button(
                  type_="button",
                  class="secondary-button",
                  disabled=state.busy || state.sessions <= 1,
                  on_click=emit(RevokeSessions),
                  @i18n.text(language, "settings.revokeSessions"),
                ),
              ]),
            ])
          } else {
            form(class="settings-form", on_submit=emit(SavePersonal), [
              if path == "/settings/profile" {
                section(class="settings-section", [
                  h2(class="sr-only", @i18n.text(language, "settings.profile")),
                  div(class="profile-photo-row", [
                    if !state.avatar_preview.is_empty() {
                      @html.img(
                        class="profile-photo",
                        src=state.avatar_preview,
                        alt=@i18n.text(language, "settings.avatarPreview"),
                      )
                    } else {
                      user_avatar(
                        {
                          ..user,
                          display_name: profile.display_name,
                          avatar_version: Some(profile.avatar_version),
                        },
                        "profile-photo",
                      )
                    },
                    div([
                      div(class="profile-photo-actions", [
                        label(
                          class="secondary-button avatar-upload",
                          for_="avatar-file",
                          @i18n.text(language, "settings.uploadAvatar"),
                        ),
                        input(
                          id="avatar-file",
                          input_type=File,
                          accept="image/png,image/jpeg,image/webp",
                          class="sr-only",
                          attrs=Attrs::build().aria_label(
                            @i18n.text(language, "settings.uploadAvatar"),
                          ),
                        ),
                        if !state.avatar_preview.is_empty() {
                          button(
                            type_="button",
                            class="primary-button",
                            disabled=state.busy,
                            on_click=emit(UploadAvatar),
                            @i18n.text(language, "settings.saveAvatar"),
                          )
                        } else if !profile.avatar_version.is_empty() {
                          button(
                            type_="button",
                            class="text-button",
                            disabled=state.busy,
                            on_click=emit(RemoveAvatar),
                            @i18n.text(language, "settings.removeAvatar"),
                          )
                        } else {
                          nothing
                        },
                      ]),
                      p(
                        class="settings-description",
                        @i18n.text(language, "settings.avatarHint"),
                      ),
                    ]),
                  ]),
                  setting_input(
                    "profile-name",
                    @i18n.text(language, "account.displayName"),
                    profile.display_name,
                    emit.map(value => PersonalField("name", value)),
                    autocomplete="name",
                  ),
                  div(class="settings-field", [
                    label(
                      for_="profile-bio",
                      @i18n.text(language, "settings.bio"),
                    ),
                    @html.textarea(
                      id="profile-bio",
                      value=profile.bio,
                      rows=3,
                      maxlength=300,
                      on_input=emit.map(value => PersonalField("bio", value)),
                      nothing,
                    ),
                  ]),
                  div(class="settings-static-row", [
                    a(
                      class="settings-inline-link",
                      href="/settings/security",
                      @i18n.text(language, "settings.manageEmails"),
                    ),
                    @html.strong(
                      if profile.email.is_empty() {
                        @i18n.text(language, "settings.noEmailAddresses")
                      } else {
                        profile.email
                      },
                    ),
                  ]),
                ])
              } else {
                section(class="settings-section", [
                  h2(
                    class="sr-only",
                    @i18n.text(language, "settings.preferences"),
                  ),
                  choice_picker(
                    "settings-language",
                    @i18n.text(language, "settings.language"),
                    profile.language,
                    @i18n.locales.map(locale => (locale.id, locale.label)),
                    emit.map(value => PersonalField("language", value)),
                  ),
                  choice_picker(
                    "settings-timezone",
                    @i18n.text(language, "settings.timezone"),
                    profile.timezone,
                    timezone_choices(language),
                    emit.map(value => PersonalField("timezone", value)),
                    search={
                      value: state.query,
                      change: emit.map(value => PersonalField("query", value)),
                      label: @i18n.text(language, "settings.searchTimezone"),
                      empty: @i18n.text(
                        language, "settings.noMatchingTimezones",
                      ),
                    },
                  ),
                  p(
                    class="settings-description",
                    @i18n.text(language, "settings.currentTime", params={
                      "time": timezone_preview(
                        profile.timezone,
                        @i18n.locale(language).tag,
                      ),
                    }),
                  ),
                  label(
                    class="settings-field-label",
                    @i18n.text(language, "settings.appearance"),
                  ),
                  div(
                    class="appearance-options",
                    attrs=Attrs::build()
                      .role("group")
                      .aria_label(@i18n.text(language, "settings.appearance")),
                    [
                      for appearance in ["light", "dark", "system"] => {
                        button(
                          type_="button",
                          class="appearance-option appearance-" + appearance,
                          on_click=emit(PersonalField("appearance", appearance)),
                          attrs=Attrs::build().aria_pressed(
                            (profile.appearance == appearance).to_string(),
                          ),
                          [
                            span(class="appearance-miniature", [
                              span(class="appearance-mini-sidebar", nothing),
                              span(class="appearance-mini-content", [
                                span(nothing),
                                span(nothing),
                                span(nothing),
                              ]),
                            ]),
                            span(
                              @i18n.text(
                                language,
                                "settings.theme." + appearance,
                              ),
                            ),
                            if profile.appearance == appearance {
                              icon("check")
                            } else {
                              nothing
                            },
                          ],
                        )
                      }
                    ],
                  ),
                  choice_picker(
                    "settings-open-document-limit",
                    @i18n.text(language, "settings.openDocumentLimit"),
                    open_limit.to_string(),
                    Array::makei(20, index => {
                      let value = (index + 1).to_string()
                      (value, value)
                    }),
                    change_open_limit.map(value => {
                      SetOpenDocumentLimit(
                        @string.parse_int(value) catch {
                          _ => default_open_document_limit
                        },
                      )
                    }),
                  ),
                  p(
                    class="settings-description",
                    @i18n.text(language, "settings.openDocumentLimitHelp"),
                  ),
                  div(class="settings-mention-email", [
                    label(class="settings-mention-email-label", [
                      @html.input(
                        input_type=Checkbox,
                        checked=profile.email_missed_mentions,
                        attrs=Attrs::build()
                          .disabled(state.busy || profile.email.is_empty())
                          .aria_describedby("settings-mention-email-help"),
                        on_change=emit.map(_ => {
                          SetMissedMentionEmail(!profile.email_missed_mentions)
                        }),
                      ),
                      span(@i18n.text(language, "settings.emailMissedMentions")),
                    ]),
                    p(
                      id="settings-mention-email-help",
                      class="settings-description",
                      @i18n.text(
                        language,
                        if profile.email.is_empty() {
                          "settings.missedMentionsNeedsEmail"
                        } else {
                          "settings.missedMentionsHelp"
                        },
                      ),
                    ),
                  ]),
                ])
              },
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
              ),
            ])
          },
          if path == "/settings/profile" {
            identity
          } else {
            nothing
          },
          error_banner(language, state.error),
        ])
      },
    ])
  })
}

///|
fn timezone_choices(language : String) -> Array[(String, String)] {
  let zones : Array[String] = @json.from_json(
    @json.parse(timezone_options_json()),
  ) catch {
    _ => ["system", "UTC"]
  }
  zones.map(zone => {
    (
      zone,
      if zone == "system" {
        @i18n.text(language, "settings.systemTimezone")
      } else {
        zone.replace(old="_", new=" ")
      },
    )
  })
}

///|
extern "js" fn upload_avatar(
  owner : String,
  data : String,
) -> @js.Promise[String] =
  #|async(owner,data)=>{try{const bytes=Uint8Array.from(atob(data.split(',')[1]),ch=>ch.charCodeAt(0));const response=await fetch('/api/account/avatar',{method:'POST',credentials:'same-origin',headers:{'Content-Type':'image/png','X-Ourdocs-Request':'1','X-Ourdocs-User':owner},body:bytes,signal:AbortSignal.timeout(30000)});return JSON.stringify({status:response.status,data:await response.json()});}catch{return JSON.stringify({status:0,data:null});}}
