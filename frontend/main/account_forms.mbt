///|
#derive(Eq)
struct AccountForm {
  username : String
  display_name : String
  email : String
  password : String
  code : String
  phase : String
  busy : Bool
  error : String
  show_password : Bool
}

///|
enum AccountFormMsg {
  Field(String, String)
  SubmitAccount
  AccountResponse(Response)
  TogglePassword
  ResendAccount
}

///|
fn account_response_error(response : Response) -> String {
  if response.data is { "error": String(error), .. } {
    error
  } else {
    response_error(response)
  }
}

///|
fn auth_form_field(
  language : String,
  id : String,
  key : String,
  value : String,
  autocomplete : String,
  emit : @rabbita.Emit[AccountFormMsg],
  hint? : String,
  password~ : Bool = false,
  email~ : Bool = false,
  show~ : Bool = false,
) -> @html.Html {
  let hint_id = id + "-hint"
  let attrs = Attrs::build()
    .spellcheck(false)
    .autocapitalize("none")
    .attribute("autocorrect", "off")
  let attrs = if hint is Some(_) {
    attrs.aria_describedby(hint_id)
  } else {
    attrs
  }
  div(class="account-field", [
    label(for_=id, @i18n.text(language, key)),
    @text_field.view(
      value,
      emit.map(value => Field(id, value)),
      size=@text_field.Standard,
      auto_complete=autocomplete,
      input_type=if password && !show {
        Password
      } else if email {
        Email
      } else {
        Text
      },
      id~,
      name=id,
      maxlength=if password { 100 } else if email { 254 } else { 80 },
      required=true,
      attrs~,
    ),
    if hint is Some(key) {
      p(id=hint_id, class="field-hint", @i18n.text(language, key))
    } else {
      nothing
    },
  ])
}

///|
fn account_forms_component(
  mode : String,
  language : @rabbita.Val[String],
  locale : @rabbita.Val[@html.Html],
  authenticated : @rabbita.Emit[User],
) -> @rabbita.Val[@html.Html] {
  let initial : AccountForm = {
    username: "",
    display_name: "",
    email: "",
    password: "",
    code: "",
    phase: if mode == "reset" {
      "code"
    } else {
      "details"
    },
    busy: false,
    error: "",
    show_password: false,
  }
  let (state, emit) = @rabbita.create_state_with_init(
    init=_ => (initial, @rabbita.none),
    update=(state, msg, emit) => {
      match msg {
        Field(name, value) =>
          (
            match name {
              "account-username" => { ..state, username: value, }
              "account-name" => { ..state, display_name: value, }
              "account-email" => { ..state, email: value, }
              "account-password" => { ..state, password: value, }
              "account-code" => { ..state, code: value, }
              _ => state
            },
            @rabbita.none,
          )
        TogglePassword =>
          ({ ..state, show_password: !state.show_password, }, @rabbita.none)
        SubmitAccount | ResendAccount if state.busy => (state, @rabbita.none)
        SubmitAccount | ResendAccount => {
          let resend = msg is ResendAccount
          let (path, body) : (String, Json) = if mode == "register" &&
            (state.phase == "details" || resend) {
            (
              "/api/register",
              {
                "username": state.username,
                "display_name": state.display_name,
                "email": state.email,
                "password": state.password,
              },
            )
          } else if mode == "register" {
            (
              "/api/register/verify",
              { "email": state.email, "code": state.code },
            )
          } else if state.phase == "details" || resend {
            ("/api/password/forgot", { "email": state.email })
          } else {
            (
              "/api/password/reset",
              {
                "email": state.email,
                "code": state.code,
                "password": state.password,
              },
            )
          }
          (
            { ..state, busy: true, error: "", },
            request(
              path,
              "POST",
              body,
              emit.map(response => AccountResponse(response)),
            ),
          )
        }
        AccountResponse(response) => {
          if response.status == 202 {
            return (
              { ..state, busy: false, phase: "code", error: "", },
              @rabbita.none,
            )
          }
          if response.status == 200 && mode == "register" {
            let user : User? = Some(@json.from_json(response.data)) catch {
              _ => None
            }
            if user is Some(user) {
              return (
                { ..state, busy: false, password: "", code: "", },
                authenticated(user),
              )
            }
          } else if response.status == 200 {
            return (
              {
                ..state,
                busy: false,
                phase: "success",
                password: "",
                code: "",
                error: "",
              },
              @rabbita.none,
            )
          }
          (
            { ..state, busy: false, error: account_response_error(response), },
            @rabbita.none,
          )
        }
      }
    },
  )
  state.view3(language, locale, (state, language, locale) => {
    let registering = mode == "register"
    let code = state.phase == "code"
    let title = if state.phase == "success" {
      "account.resetSuccess"
    } else if registering && code {
      "account.verifyTitle"
    } else if registering {
      "account.registerTitle"
    } else if code {
      "account.resetTitle"
    } else {
      "account.forgotTitle"
    }
    div(class="login-page", [
      header(class="login-header", [brand(), locale]),
      main_(class="account-main", [
        section(class="login-panel account-panel", [
          h1(@i18n.text(language, title)),
          p(
            class="panel-description",
            @i18n.text(
              language,
              if state.phase == "success" {
                "account.resetSuccessHint"
              } else if code {
                "account.codeHint"
              } else if registering {
                "account.registerHint"
              } else {
                "account.forgotHint"
              },
            ),
          ),
          if state.phase == "success" {
            a(
              class="primary-button sign-in",
              href="/login",
              @i18n.text(language, "auth.submit"),
            )
          } else {
            form(
              on_submit=emit(SubmitAccount),
              attrs=Attrs::build().aria_busy(state.busy.to_string()),
              [
                if registering && !code {
                  auth_form_field(
                    language,
                    "account-username",
                    "auth.username",
                    state.username,
                    "username",
                    emit,
                    hint="account.registerUsernameHint",
                  )
                } else {
                  nothing
                },
                if registering && !code {
                  auth_form_field(
                    language,
                    "account-name",
                    "account.displayName",
                    state.display_name,
                    "name",
                    emit,
                    hint="account.registerDisplayNameHint",
                  )
                } else {
                  nothing
                },
                auth_form_field(
                  language,
                  "account-email",
                  "account.email",
                  state.email,
                  "email",
                  emit,
                  email=true,
                ),
                if code {
                  auth_form_field(
                    language,
                    "account-code",
                    "account.code",
                    state.code,
                    "one-time-code",
                    emit,
                  )
                } else {
                  nothing
                },
                if (registering && !code) || (!registering && code) {
                  div([
                    auth_form_field(
                      language,
                      "account-password",
                      "account.newPassword",
                      state.password,
                      "new-password",
                      emit,
                      password=true,
                      show=state.show_password,
                    ),
                    p(
                      class="field-hint",
                      @i18n.text(language, "account.passwordHint"),
                    ),
                    button(
                      type_="button",
                      class="text-button password-toggle",
                      on_click=emit(TogglePassword),
                      attrs=Attrs::build().aria_pressed(
                        state.show_password.to_string(),
                      ),
                      @i18n.text(
                        language,
                        if state.show_password {
                          "account.hidePassword"
                        } else {
                          "account.showPassword"
                        },
                      ),
                    ),
                  ])
                } else {
                  nothing
                },
                error_banner(language, state.error),
                button(
                  type_="submit",
                  class="primary-button sign-in",
                  disabled=state.busy,
                  @i18n.text(
                    language,
                    if state.busy {
                      "account.working"
                    } else if registering && code {
                      "account.verify"
                    } else if registering {
                      "account.register"
                    } else if code {
                      "account.reset"
                    } else {
                      "account.sendCode"
                    },
                  ),
                ),
                if code {
                  div(class="account-links", [
                    button(
                      type_="button",
                      class="text-button",
                      disabled=state.busy,
                      on_click=emit(ResendAccount),
                      @i18n.text(language, "account.resend"),
                    ),
                    if registering {
                      nothing
                    } else {
                      a(
                        href="/forgot-password",
                        @i18n.text(language, "account.requestNewCode"),
                      )
                    },
                  ])
                } else if !registering {
                  div(
                    class="account-links",
                    a(
                      href="/reset-password",
                      @i18n.text(language, "account.haveCode"),
                    ),
                  )
                } else {
                  nothing
                },
              ],
            )
          },
          div(class="account-links", [
            a(href="/login", @i18n.text(language, "account.backToLogin")),
            if registering {
              nothing
            } else {
              a(href="/register", @i18n.text(language, "account.register"))
            },
          ]),
        ]),
      ]),
    ])
  })
}

///|
fn signed_out_component(
  path : @rabbita.Val[String],
  language : @rabbita.Val[String],
  locale : @rabbita.Val[@html.Html],
  error : @rabbita.Val[String],
  authenticated : @rabbita.Emit[User],
) -> @rabbita.Val[@html.Html] {
  path.switch_by(
    path => {
      if path.has_prefix("/invitations/") {
        pending_invitation(path[13:].to_owned()) |> ignore
      }
      if document_share_path(path) {
        pending_document_share() |> ignore
      }
      match path {
        "/register" =>
          account_forms_component("register", language, locale, authenticated)
        "/forgot-password" =>
          account_forms_component("forgot", language, locale, authenticated)
        "/reset-password" =>
          account_forms_component("reset", language, locale, authenticated)
        _ => login_component(language, locale, error, authenticated)
      }
    },
    by=path => path,
  )
}

///|
extern "js" fn pending_invitation(code : String) -> String =
  #|code=>{try{if(/^[a-f0-9]{32}$/.test(code))sessionStorage.setItem('ourdocs.pending-invitation',code);const value=sessionStorage.getItem('ourdocs.pending-invitation')||'';return /^[a-f0-9]{32}$/.test(value)?value:'';}catch{return '';}}

///|
extern "js" fn clear_pending_invitation() -> Unit =
  #|()=>{try{sessionStorage.removeItem('ourdocs.pending-invitation');}catch{}}
