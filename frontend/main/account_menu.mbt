///|
#derive(Eq)
struct AccountMenu {
  opened : Bool
  menu : @menu.State
  path : String
}

///|
enum AccountMenuMsg {
  ToggleAccount
  AccountEvent(@menu.Event)
}

///|
fn account_menu_component(
  session : @rabbita.Val[SessionState],
  language : @rabbita.Val[String],
  path : @rabbita.Val[String],
  logout : @rabbita.Cmd,
) -> @rabbita.Val[@html.Html] {
  let input = session.map3(language, path, (session, language, path) => {
    (session, language, path)
  })
  let (state, emit) = @rabbita.create_state_with_input(
    input~,
    init=(_, input) => {
      (
        { opened: false, menu: @menu.State::new(), path: input.2, },
        @rabbita.none,
      )
    },
    update=(state : AccountMenu, input, msg, _) => {
      let (session, language, path) = input
      let items = account_menu_items(language, session.busy)
      let close = { ..state, opened: false, path, }
      let position = @cmd.custom_cmd(
        _ => @menu.sync("account-menu"),
        kind=@cmd.after_render,
      )
      match msg {
        ToggleAccount =>
          ({ opened: !state.opened, menu: @menu.State::new(), path, }, position)
        AccountEvent(Open(_, last)) =>
          (
            {
              opened: true,
              path,
              menu: @menu.update(
                items,
                @menu.State::new(),
                if last {
                  Last
                } else {
                  First
                },
              ).state,
            },
            position,
          )
        AccountEvent(event) if state.opened && state.path == path => {
          let result = @menu.update(items, state.menu, event)
          match result.effect {
            Run("sign-out") => (close, logout)
            Run(action) =>
              (
                close,
                @nav.push_url(
                  match action {
                    "preferences" => "/settings/preferences"
                    "security" => "/settings/security"
                    _ => "/settings/profile"
                  },
                ),
              )
            Close(restore) =>
              (
                close,
                @cmd.custom_cmd(
                  _ => {
                    @menu.sync("account-menu")
                    if restore {
                      focus_account_trigger()
                    }
                  },
                  kind=@cmd.after_render,
                ),
              )
            _ => ({ ..state, menu: result.state, }, position)
          }
        }
        _ => (close, position)
      }
    },
    subscriptions=(_, _, emit) => {
      @menu.subscription(
        "account-menu",
        "account-menu-trigger",
        emit.map(event => AccountEvent(event)),
      )
    },
  )
  state.view2(input, (state, input) => {
    let (session, language, path) = input
    guard session.user is Some(user) else { return nothing }
    let opened = state.opened && state.path == path
    div(class="user-row", [
      button(
        type_="button",
        id="account-menu-trigger",
        class="account-menu-trigger",
        on_click=emit(ToggleAccount),
        attrs=Attrs::build()
          .aria_label(@i18n.text(language, "account.menu"))
          .aria_controls("account-menu")
          .aria_haspopup("menu")
          .aria_expanded(opened.to_string())
          .data_set("menu-trigger", "account-menu")
          .data_set("menu-target", "account")
          .data_set("menu-open-on", "click"),
        [
          user_avatar(user, "user-avatar"),
          span(class="user-info", [
            @html.strong(user.display_name),
            span("@" + user.username),
          ]),
          icon("chevron-down"),
        ],
      ),
      if opened {
        @menu.view(
          "account-menu",
          account_menu_items(language, session.busy),
          state.menu,
          emit.map(event => AccountEvent(event)),
          class_="editor-floating account-menu-panel",
          attrs=Attrs::build()
            .data_set("menu-anchor", "trigger")
            .data_set("menu-target", "account")
            .data_set("menu-focus", "keyboard"),
          label=@i18n.text(language, "account.menu"),
          heading=div(class="account-menu-heading", [
            @html.strong(user.display_name),
            span("@" + user.username),
          ]),
          footer=nothing,
          icon~,
        )
      } else {
        nothing
      },
    ])
  })
}

///|
fn account_menu_items(language : String, busy : Bool) -> Array[@menu.Item] {
  [
    @menu.Item::new(
      "profile",
      @i18n.text(language, "settings.personal"),
      icon="users",
    ),
    @menu.Item::new(
      "preferences",
      @i18n.text(language, "settings.preferences"),
      icon="settings",
    ),
    @menu.Item::new(
      "security",
      @i18n.text(language, "settings.security"),
      icon="lock",
    ),
    @menu.Item::separator(),
    @menu.Item::new(
      "sign-out",
      @i18n.text(language, "auth.signOut"),
      icon="logout",
      disabled=busy,
    ),
  ]
}

///|
extern "js" fn focus_account_trigger() -> Unit =
  #|()=>document.getElementById('account-menu-trigger')?.focus({preventScroll:true})
