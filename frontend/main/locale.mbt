///|
#derive(Eq)
struct ChromePreferences {
  language : String
  appearance : String
  busy : Bool
  error : String
}

///|
enum ChromePreferenceMsg {
  SelectLanguage(String, String)
  SelectAppearance(String, String)
  AppliedPreferences(String, String)
  SavedChromePreferences(Response)
}

///|
fn locale_component(
  session : @rabbita.Val[SessionState],
) -> (@rabbita.Val[String], @rabbita.Val[@html.Html]) {
  let (state, emit) = @rabbita.create_state_with_init(
    init=_ => {
      let language = @i18n.locale(saved_language()).id
      apply_language(language, @i18n.locale(language).tag)
      (
        ChromePreferences::{
          language,
          appearance: saved_appearance(),
          busy: false,
          error: "",
        },
        @rabbita.none,
      )
    },
    update=(state, msg, emit) => {
      match msg {
        SelectLanguage(language, owner) => {
          apply_language(language, @i18n.locale(language).tag)
          (
            { ..state, language, busy: true, error: "", },
            save_chrome_preference(
              owner,
              "language",
              language,
              emit.map(response => SavedChromePreferences(response)),
            ),
          )
        }
        SelectAppearance(appearance, owner) => {
          apply_appearance(appearance)
          (
            { ..state, appearance, busy: true, error: "", },
            save_chrome_preference(
              owner,
              "appearance",
              appearance,
              emit.map(response => SavedChromePreferences(response)),
            ),
          )
        }
        AppliedPreferences(language, appearance) => {
          apply_language(language, @i18n.locale(language).tag)
          ({ ..state, language, appearance, }, @rabbita.none)
        }
        SavedChromePreferences(response) =>
          if response.status == 200 {
            let settings : AccountSettings? = Some(
              @json.from_json(response.data),
            ) catch {
              _ => None
            }
            if settings is Some(settings) {
              cache_saved_chrome_preferences(
                settings.language,
                settings.timezone,
                settings.appearance,
              )
            }
            ({ ..state, busy: false, error: "", }, @rabbita.none)
          } else if response.status == 204 {
            ({ ..state, busy: false, error: "", }, @rabbita.none)
          } else {
            ({ ..state, busy: false, error: "preferenceSave", }, @rabbita.none)
          }
      }
    },
    subscriptions=(_, emit) => {
      @sub.batch([
        @sub.custom_sub(
          "account-language",
          Global,
          PreferenceBinding(
            emit.map(value => AppliedPreferences(value.0, value.1)),
          ),
          @sub.SubLoader(load_preferences),
        ),
      ])
    },
  )
  (
    state.map(state => state.language),
    state.view2(session, (state, session) => {
      let owner = session.user.map(user => user.id).unwrap_or("")
      let language = state.language
      div(class="chrome-preferences", [
        chrome_picker(
          "chrome-language",
          @i18n.text(language, "settings.language"),
          "globe",
          state.language,
          @i18n.locales.map(locale => (locale.id, locale.label)),
          emit.map(value => SelectLanguage(value, owner)),
          disabled=state.busy,
        ),
        chrome_picker(
          "chrome-appearance",
          @i18n.text(language, "settings.appearance"),
          if state.appearance == "dark" {
            "moon"
          } else if state.appearance == "light" {
            "sun"
          } else {
            "monitor"
          },
          state.appearance,
          [
            for value in ["light", "dark", "system"] => {
              (value, @i18n.text(language, "settings.theme." + value))
            }
          ],
          emit.map(value => SelectAppearance(value, owner)),
          show_value=false,
          disabled=state.busy,
        ),
        if !state.error.is_empty() {
          span(
            class="chrome-preference-error",
            attrs=Attrs::build().role("status"),
            @i18n.text(language, "error." + state.error),
          )
        } else {
          nothing
        },
      ])
    }),
  )
}

///|
fn chrome_picker(
  id : String,
  label_text : String,
  icon_name : String,
  value : String,
  options : Array[(String, String)],
  change : @rabbita.Emit[String],
  disabled~ : Bool = false,
  show_value~ : Bool = true,
) -> @html.Html {
  @select.view(
    id + "-trigger",
    label_text,
    value,
    options,
    change,
    disabled~,
    compact=true,
    prefix=icon(icon_name),
    chevron=icon("chevron-down"),
    show_value~,
    attrs=Attrs::build().data_set("tooltip", label_text),
  )
}

///|
fn save_chrome_preference(
  owner : String,
  field : String,
  value : String,
  done : @rabbita.Emit[Response],
) -> @rabbita.Cmd {
  if owner.is_empty() {
    done({ status: 204, data: Json::null(), })
  } else {
    request(
      "/api/account/preferences",
      "PUT",
      { "field": field, "value": value },
      done,
      owner~,
    )
  }
}

///|
extern "js" fn saved_appearance() -> String =
  #|()=>document.documentElement.dataset.appearance||'system'

///|
extern "js" fn apply_appearance(value : String) -> Unit =
  #|value=>{document.documentElement.dataset.appearance=value;document.documentElement.dataset.theme=value==='dark'||(value==='system'&&matchMedia('(prefers-color-scheme:dark)').matches)?'dark':'light';document.querySelector('meta[name="color-scheme"]')?.setAttribute('content',value==='system'?'light dark':value);try{localStorage.setItem('ourdocs.guest-appearance',value);}catch{}}

///|
extern "js" fn cache_saved_chrome_preferences(
  language : String,
  timezone : String,
  appearance : String,
) -> Unit =
  #|(language,timezone,appearance)=>{try{const owner=localStorage.getItem('ourdocs.active-preferences');if(owner)localStorage.setItem('ourdocs.preferences:'+owner,JSON.stringify({owner,language,timezone,appearance}));}catch{}document.dispatchEvent(new CustomEvent('ourdocs:preferences-updated',{detail:{language,timezone,appearance}}));}
