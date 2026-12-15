///|
#derive(Eq)
struct ThemeShortcut {
  appearance : String
  busy : Bool
}

///|
enum ChromePreferenceMsg {
  SelectGuestLanguage(String)
  SelectTheme(String, String)
  AppliedPreferences(String, String)
  SavedTheme(String, Response)
}

///|
fn locale_component(
  session : @rabbita.Val[SessionState],
  expired : @rabbita.Cmd,
) -> (
  @rabbita.Val[String],
  @rabbita.Val[@html.Html],
  @rabbita.Val[ThemeShortcut],
  @rabbita.Emit[(String, String)],
) {
  let (state, emit) = @rabbita.create_state_with_input(
    input=session.map(state => state.user.map(user => user.id)),
    init=(_, _) => {
      let language = @i18n.locale(saved_language()).id
      apply_language(language, @i18n.locale(language).tag)
      ((language, saved_appearance(), None), @rabbita.none)
    },
    update=(state, owner, msg, emit) => {
      let (language, appearance, pending) = state
      match msg {
        SelectGuestLanguage(language) if owner is None => {
          apply_language(language, @i18n.locale(language).tag)
          ((language, appearance, pending), @rabbita.none)
        }
        SelectTheme(id, selected) if owner == Some(id) &&
          pending != owner &&
          selected != appearance =>
          (
            (language, appearance, owner),
            request(
              "/api/account/preferences",
              "PUT",
              { "field": "appearance", "value": selected },
              emit.map(response => SavedTheme(id, response)),
              owner=id,
            ),
          )
        AppliedPreferences(language, appearance) => {
          apply_language(language, @i18n.locale(language).tag)
          ((language, appearance, pending), @rabbita.none)
        }
        SavedTheme(id, response) if pending == Some(id) => {
          let next = (language, appearance, None)
          guard owner == Some(id) else { return (next, @rabbita.none) }
          if response.status == 401 {
            return (next, expired)
          }
          if response.status == 200 {
            let settings : AccountSettings? = Some(
              @json.from_json(response.data),
            ) catch {
              _ => None
            }
            if settings is Some(settings) {
              apply_account_preferences(
                id,
                settings.language,
                @i18n.locale(settings.language).tag,
                settings.timezone,
                settings.appearance,
              )
              notify_theme_saved(settings.appearance)
              return (
                (settings.language, settings.appearance, None),
                @rabbita.none,
              )
            }
          }
          (
            next,
            @toast.show(
              "settings:theme",
              @i18n.text(language, "error.themeSave"),
              tone=Error,
            ),
          )
        }
        _ => (state, @rabbita.none)
      }
    },
    subscriptions=(_, _, emit) => {
      @sub.custom_sub(
        "account-language",
        Global,
        PreferenceBinding(
          emit.map(value => AppliedPreferences(value.0, value.1)),
        ),
        @sub.SubLoader(load_preferences),
      )
    },
  )
  let language = state.map(state => state.0)
  (
    language,
    language.view(language => {
      div(class="login-language", [
        @select.view(
          "chrome-language-trigger",
          @i18n.text(language, "settings.language"),
          language,
          @i18n.locales.map(locale => (locale.id, locale.label)),
          emit.map(value => SelectGuestLanguage(value)),
          compact=true,
          prefix=icon("globe"),
          chevron=icon("chevron-down"),
          attrs=Attrs::build().data_set(
            "tooltip",
            @i18n.text(language, "settings.language"),
          ),
        ),
      ])
    }),
    state.map2(session, (state, session) => {
      let (_, appearance, pending) = state
      {
        appearance,
        busy: pending is Some(id) && session.user is Some(user) && user.id == id,
      }
    }),
    emit.map(entry => SelectTheme(entry.0, entry.1)),
  )
}

///|
extern "js" fn saved_appearance() -> String =
  #|() => document.documentElement.dataset.appearance || 'system'

///|
extern "js" fn notify_theme_saved(appearance : String) -> Unit =
  #|appearance => document.dispatchEvent(new CustomEvent('ourdocs:theme-saved', { detail: appearance }))
