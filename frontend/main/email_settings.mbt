///|
#derive(Eq, @json.FromJson)
struct LinkedEmail {
  address : String
  primary : Bool
}

///|
#derive(Eq)
enum EmailSettingsStep {
  EmailList
  EmailAddress
  EmailVerification
  EmailRemoval
}

///|
#derive(Eq)
struct EmailSettings {
  addresses : Array[LinkedEmail]?
  step : EmailSettingsStep
  address : String
  password : String
  code : String
  busy : Bool
  error : String
}

///|
enum EmailSettingsMsg {
  LoadEmails
  OpenAddEmail
  OpenRemoveEmail(String)
  CancelEmail
  ChangeEmailAddress(String)
  ChangeEmailPassword(String)
  ChangeEmailCode(String)
  SubmitEmail
  EmailResult(EmailSettingsStep, Response)
}

///|
fn email_settings_component(
  user : User,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
) -> @rabbita.Val[@html.Html] {
  let initial = EmailSettings::{
    addresses: None,
    step: EmailList,
    address: "",
    password: "",
    code: "",
    busy: false,
    error: "",
  }
  let (state, emit) = @rabbita.create_state_with_input(
    input=language,
    init=(emit, _) => (initial, emit(LoadEmails)),
    update=(state, language, msg, emit) => {
      match msg {
        LoadEmails =>
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/account/emails",
              "GET",
              Json::null(),
              emit.map(response => EmailResult(EmailList, response)),
              owner=user.id,
            ),
          )
        OpenAddEmail =>
          (
            { ..initial, addresses: state.addresses, step: EmailAddress, },
            focus_settings_control("new-email-address"),
          )
        OpenRemoveEmail(address) =>
          (
            {
              ..initial,
              addresses: state.addresses,
              step: EmailRemoval,
              address,
            },
            focus_settings_control("email-current-password"),
          )
        CancelEmail if !state.busy =>
          (
            { ..initial, addresses: state.addresses, },
            focus_settings_control(
              if state.step == EmailRemoval {
                "remove-email-" + encoded(state.address)
              } else {
                "add-email-address"
              },
            ),
          )
        ChangeEmailAddress(address) =>
          ({ ..state, address, error: "", }, @rabbita.none)
        ChangeEmailPassword(password) =>
          ({ ..state, password, error: "", }, @rabbita.none)
        ChangeEmailCode(code) => ({ ..state, code, error: "", }, @rabbita.none)
        SubmitEmail if !state.busy && state.step != EmailList => {
          let address = state.address.trim().to_owned()
          let (path, payload) : (String, Json) = if state.step ==
            EmailVerification {
            ("verify", { "email": address, "code": state.code })
          } else {
            (
              if state.step == EmailAddress {
                "request"
              } else {
                "remove"
              },
              { "email": address, "current": state.password },
            )
          }
          let step = state.step
          (
            { ..state, address, busy: true, error: "", },
            request(
              "/api/account/emails/" + path,
              "POST",
              payload,
              emit.map(response => EmailResult(step, response)),
              owner=user.id,
            ),
          )
        }
        EmailResult(step, response) => {
          if response.status == 401 {
            return (initial, expired)
          }
          if step == EmailAddress && response.status == 202 {
            return (
              { ..state, step: EmailVerification, password: "", busy: false, },
              focus_settings_control("link-email-code"),
            )
          }
          if response.status == 200 {
            let addresses : Array[LinkedEmail]? = Some(
              @json.from_json(response.data),
            ) catch {
              _ => None
            }
            if addresses is Some(_) {
              return (
                { ..initial, addresses, },
                if step == EmailList {
                  @rabbita.none
                } else {
                  @rabbita.batch([
                    focus_settings_control("add-email-address"),
                    @toast.show(
                      "settings:emails",
                      @i18n.text(
                        language,
                        if step == EmailRemoval {
                          "settings.emailRemoved"
                        } else {
                          "settings.emailLinked"
                        },
                      ),
                      tone=Success,
                    ),
                  ])
                },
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
    email_settings_view(state, language, emit)
  })
}

///|
fn email_settings_view(
  state : EmailSettings,
  language : String,
  emit : @rabbita.Emit[EmailSettingsMsg],
) -> @html.Html {
  section(class="settings-section", [
    div(class="settings-identity-row", [
      h2(@i18n.text(language, "settings.emailAddresses")),
      if state.addresses is Some(_) && state.step == EmailList {
        button(
          id="add-email-address",
          type_="button",
          class="secondary-button",
          on_click=emit(OpenAddEmail),
          @i18n.text(language, "settings.addEmail"),
        )
      } else {
        nothing
      },
    ]),
    p(
      class="settings-description",
      @i18n.text(language, "settings.emailAddressesHint"),
    ),
    if state.addresses is Some(addresses) {
      if addresses.is_empty() {
        p(
          class="settings-description",
          @i18n.text(language, "settings.noEmailAddresses"),
        )
      } else {
        div([
          @html.ul(
            class="settings-email-list",
            attrs=Attrs::build().role("list"),
            addresses.map(email => {
              @html.li(class="settings-identity-row", [
                div([
                  span(class="settings-email-address", email.address),
                  if email.primary {
                    span(
                      class="settings-description settings-email-primary",
                      @i18n.text(language, "settings.primaryEmail"),
                    )
                  } else {
                    nothing
                  },
                ]),
                if addresses.length() > 1 && state.step == EmailList {
                  button(
                    id="remove-email-" + encoded(email.address),
                    type_="button",
                    class="text-button",
                    on_click=emit(OpenRemoveEmail(email.address)),
                    attrs=Attrs::build().aria_label(
                      @i18n.text(language, "settings.removeEmailLabel", params={
                        "email": email.address,
                      }),
                    ),
                    @i18n.text(language, "settings.removeEmail"),
                  )
                } else {
                  nothing
                },
              ])
            }),
          ),
          if addresses.length() == 1 {
            p(
              class="settings-description",
              @i18n.text(language, "settings.keepEmail"),
            )
          } else {
            nothing
          },
        ])
      }
    } else if state.busy {
      p(
        class="settings-description",
        attrs=Attrs::build().role("status"),
        @i18n.text(language, "account.working"),
      )
    } else {
      div([
        error_banner(language, state.error),
        button(
          type_="button",
          class="secondary-button",
          on_click=emit(LoadEmails),
          @i18n.text(language, "action.retry"),
        ),
      ])
    },
    if state.step != EmailList {
      email_settings_form(state, language, emit)
    } else {
      nothing
    },
  ])
}

///|
fn email_settings_form(
  state : EmailSettings,
  language : String,
  emit : @rabbita.Emit[EmailSettingsMsg],
) -> @html.Html {
  form(class="settings-form settings-email-form", on_submit=emit(SubmitEmail), [
    match state.step {
      EmailVerification =>
        div([
          p(
            id="link-email-code-help",
            class="settings-description",
            @i18n.text(language, "settings.verifyEmailHint", params={
              "email": state.address,
            }),
          ),
          setting_input(
            "link-email-code",
            @i18n.text(language, "account.code"),
            state.code,
            emit.map(value => ChangeEmailCode(value)),
            autocomplete="one-time-code",
            required=true,
            disabled=state.busy,
            maxlength=32,
            attrs=Attrs::build()
              .aria_describedby("link-email-code-help")
              .spellcheck(false)
              .autocapitalize("none")
              .attribute("autocorrect", "off"),
          ),
        ])
      EmailAddress | EmailRemoval =>
        div([
          if state.step == EmailAddress {
            setting_input(
              "new-email-address",
              @i18n.text(language, "account.email"),
              state.address,
              emit.map(value => ChangeEmailAddress(value)),
              email=true,
              autocomplete="email",
              required=true,
              disabled=state.busy,
              maxlength=254,
              attrs=Attrs::build()
                .spellcheck(false)
                .autocapitalize("none")
                .attribute("autocorrect", "off"),
            )
          } else {
            p(
              id="remove-email-help",
              class="settings-description",
              @i18n.text(language, "settings.removeEmailHint", params={
                "email": state.address,
              }),
            )
          },
          setting_input(
            "email-current-password",
            @i18n.text(language, "settings.currentPassword"),
            state.password,
            emit.map(value => ChangeEmailPassword(value)),
            password=true,
            disabled=state.busy,
            autocomplete="current-password",
            maxlength=100,
            attrs=if state.step == EmailRemoval {
              Attrs::build().aria_describedby("remove-email-help")
            } else {
              Attrs::build()
            },
          ),
        ])
      EmailList => nothing
    },
    error_banner(language, state.error),
    div(class="settings-save-row settings-identity-actions", [
      button(
        type_="submit",
        class=if state.step == EmailRemoval {
          "danger-button"
        } else {
          "primary-button"
        },
        disabled=state.busy,
        @i18n.text(
          language,
          if state.busy {
            "account.working"
          } else {
            match state.step {
              EmailVerification => "settings.verifyEmail"
              EmailRemoval => "settings.removeEmail"
              _ => "settings.sendEmailCode"
            }
          },
        ),
      ),
      button(
        type_="button",
        class="secondary-button",
        disabled=state.busy,
        on_click=emit(CancelEmail),
        @i18n.text(language, "action.cancel"),
      ),
    ]),
  ])
}
