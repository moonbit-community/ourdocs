///|
#derive(Eq)
struct LoginModel {
  username : String
  password : String
  busy : Bool
  error : String
}

///|
enum LoginMsg {
  Username(String)
  Password(String)
  LoginSubmit
  LoginResponse(Response)
}

///|
fn login_component(
  language : @rabbita.Val[String],
  locale : @rabbita.Val[@html.Html],
  session_error : @rabbita.Val[String],
  authenticated : @rabbita.Emit[User],
) -> @rabbita.Val[@html.Html] {
  let (state, emit) = @rabbita.create_state_with_init(
    init=_ => {
      ({ username: "", password: "", busy: false, error: "", }, @rabbita.none)
    },
    update=(model, msg, emit) => {
      match msg {
        Username(username) => ({ ..model, username, }, @rabbita.none)
        Password(password) => ({ ..model, password, }, @rabbita.none)
        LoginSubmit if model.busy => (model, @rabbita.none)
        LoginSubmit =>
          (
            { ..model, busy: true, error: "", },
            request(
              "/api/login",
              "POST",
              { "username": model.username, "password": model.password },
              emit.map(response => LoginResponse(response)),
            ),
          )
        LoginResponse(response) =>
          if response.status == 200 {
            try {
              let user : User = @json.from_json(response.data)
              ({ ..model, password: "", busy: false, }, authenticated(user))
            } catch {
              _ => ({ ..model, busy: false, error: "server", }, @rabbita.none)
            }
          } else {
            (
              {
                ..model,
                busy: false,
                error: if response.status == 401 {
                  "credentials"
                } else {
                  account_response_error(response)
                },
              },
              @rabbita.none,
            )
          }
      }
    },
  )
  state.view4(language, locale, session_error, (model, language, locale, error) => {
    login_view(model, language, locale, error, emit)
  })
}

///|
fn login_view(
  model : LoginModel,
  language : String,
  locale : @html.Html,
  session_error : String,
  emit : @rabbita.Emit[LoginMsg],
) -> @html.Html {
  div(class="login-page", [
    header(class="login-header", [brand(), locale]),
    main_(class="login-main", [
      section(class="login-intro", [
        div(class="intro-symbol", icon("document")),
        h1(@i18n.text(language, "auth.intro.title")),
        p(class="intro-copy", @i18n.text(language, "auth.intro.description")),
        div(class="intro-preview", [
          div(class="preview-sidebar", [
            span(class="preview-avatar", "O"),
            div(class="preview-line", nothing),
            div(class="preview-line short", nothing),
          ]),
          div(class="preview-paper", [
            icon("document"),
            h2(@i18n.text(language, "auth.preview.title")),
            p(@i18n.text(language, "auth.preview.description")),
            div(class="preview-line", nothing),
            div(class="preview-line", nothing),
            div(class="preview-line short", nothing),
          ]),
        ]),
      ]),
      section(class="login-panel", [
        h2(@i18n.text(language, "auth.title")),
        p(class="panel-description", @i18n.text(language, "auth.description")),
        form(
          on_submit=emit(LoginSubmit),
          attrs=Attrs::build().aria_busy(
            if model.busy {
              "true"
            } else {
              "false"
            },
          ),
          [
            label(for_="username", @i18n.text(language, "auth.username")),
            input(
              id="username",
              name="username",
              auto_complete="username",
              required=true,
              maxlength=254,
              value=model.username,
              placeholder=@i18n.text(language, "auth.usernamePlaceholder"),
              on_input=emit.map(value => Username(value)),
              attrs=Attrs::build()
                .spellcheck(false)
                .autocapitalize("none")
                .attribute("autocorrect", "off"),
            ),
            p(class="field-hint", @i18n.text(language, "account.loginHint")),
            label(for_="password", @i18n.text(language, "auth.password")),
            input(
              id="password",
              name="password",
              input_type=Password,
              auto_complete="current-password",
              required=true,
              maxlength=72,
              value=model.password,
              placeholder=@i18n.text(language, "auth.passwordPlaceholder"),
              on_input=emit.map(value => Password(value)),
            ),
            error_banner(
              language,
              if model.error.is_empty() {
                session_error
              } else {
                model.error
              },
            ),
            button(
              class="primary-button sign-in",
              type_="submit",
              disabled=model.busy,
              @i18n.text(
                language,
                if model.busy {
                  "auth.submitting"
                } else {
                  "auth.submit"
                },
              ),
            ),
          ],
        ),
        div(class="account-links", [
          a(href="/register", @i18n.text(language, "account.register")),
          a(
            href="/forgot-password",
            @i18n.text(language, "account.forgotTitle"),
          ),
        ]),
        div(class="test-accounts", [
          h2(@i18n.text(language, "preview.title")),
          p(@i18n.text(language, "preview.accounts")),
          div(class="account-row", [
            @html.code("alice"),
            span(@i18n.text(language, "preview.productSpace")),
          ]),
          div(class="account-row", [
            @html.code("bob"),
            span(@i18n.text(language, "preview.engineeringSpace")),
          ]),
          div(class="account-row", [
            @html.code("charlie"),
            span(@i18n.text(language, "preview.productSpace")),
          ]),
          p(class="test-password", [
            span(@i18n.text(language, "preview.password")),
            @html.code("Ourdocs123!"),
          ]),
        ]),
      ]),
    ]),
    footer(class="login-footer", @i18n.text(language, "preview.footer")),
  ])
}
