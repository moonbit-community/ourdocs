///|
#derive(Eq, @json.FromJson, @json.ToJson)
struct AccountSettings {
  display_name : String
  username : String?
  can_change_username : Bool?
  email : String
  language : String
  timezone : String
  appearance : String
  bio : String
  avatar_version : String
  email_missed_mentions : Bool
}

///|
fn AccountSettings::initial(user : User) -> AccountSettings {
  {
    display_name: user.display_name,
    username: Some(user.username),
    can_change_username: None,
    email: "",
    language: @i18n.stored_language(),
    timezone: "system",
    appearance: "system",
    bio: "",
    avatar_version: user.avatar_version.unwrap_or(""),
    email_missed_mentions: false,
  }
}

///|
fn account_preferences(
  user : User,
  session_emit : @rabbita.Emit[SessionMsg],
) -> (@rabbita.Val[AccountSettings], @rabbita.Emit[AccountSettings]) {
  let (settings, change) = @rabbita.create_variable(
    AccountSettings::initial(user),
  )
  let (_, emit) = @rabbita.create_state_with_init(
    init=emit => {
      (
        false,
        request(
          "/api/account/settings",
          "GET",
          Json::null(),
          emit,
          owner=user.id,
        ),
      )
    },
    update=(loaded, response : Response, _) => {
      if response.status == 200 {
        let next : AccountSettings? = Some(@json.from_json(response.data)) catch {
          _ => None
        }
        if next is Some(next) {
          apply_account_preferences(
            user.id,
            next.language,
            @i18n.locale(next.language).tag,
            next.timezone,
            next.appearance,
          )
          return (
            true,
            @rabbita.batch([
              change(_ => next),
              session_emit(
                ProfileChanged(next.display_name, next.avatar_version),
              ),
            ]),
          )
        }
      }
      (loaded, @rabbita.none)
    },
  )
  // Keep the initial request's state alive together with the preference value.
  let _ = emit
  (
    settings,
    @cmd.Emit(next => {
      apply_account_preferences(
        user.id,
        next.language,
        @i18n.locale(next.language).tag,
        next.timezone,
        next.appearance,
      )
      @rabbita.batch([
        change(_ => next),
        session_emit(ProfileChanged(next.display_name, next.avatar_version)),
      ])
    }),
  )
}

///|
fn user_avatar(user : User, class_name : String) -> @html.Html {
  span(class=class_name, attrs=Attrs::build().aria_hidden("true"), [
    if user.avatar_version is Some(version) && !version.is_empty() {
      @html.img(
        src="/api/users/" + encoded(user.id) + "/avatar?v=" + version,
        alt="",
        attrs=Attrs::build().attribute("data-profile-avatar", user.id),
      )
    } else {
      text(
        user.display_name
        .iter()
        .next()
        .map(char => char.to_string().to_upper())
        .unwrap_or("?"),
      )
    },
  ])
}

///|
extern "js" fn apply_account_preferences(
  owner : String,
  language : String,
  tag : String,
  timezone : String,
  appearance : String,
) -> Unit =
  #|(owner,language,tag,timezone,appearance)=>{
  #| const value={owner,language,timezone,appearance};try{localStorage.setItem('ourdocs.preferences:'+owner,JSON.stringify(value));localStorage.setItem('ourdocs.active-preferences',owner);}catch{}
  #| document.documentElement.lang=tag;document.documentElement.dataset.appearance=appearance;
  #| const dark=appearance==='dark'||(appearance==='system'&&matchMedia('(prefers-color-scheme:dark)').matches);
  #| document.documentElement.dataset.theme=dark?'dark':'light';document.querySelector('meta[name="color-scheme"]')?.setAttribute('content',appearance==='system'?'light dark':appearance);
  #| window[Symbol.for('ourdocs.timezone')]=timezone;document.dispatchEvent(new CustomEvent('ourdocs:language',{detail:{language,appearance}}));
  #| }

///|
extern "js" fn listen_preferences(
  changed : (String, String) -> Unit,
) -> () -> Unit =
  #|changed => {
  #|  const root = document.documentElement;
  #|  const media = matchMedia('(prefers-color-scheme: dark)');
  #|  const onLanguage = event => changed(event.detail.language, event.detail.appearance);
  #|  const apply = () => {
  #|    const appearance = root.dataset.appearance || 'system';
  #|    const dark = appearance === 'dark' || (appearance === 'system' && media.matches);
  #|    root.dataset.theme = dark ? 'dark' : 'light';
  #|  };
  #|  const onStorage = event => {
  #|    try {
  #|      const owner = localStorage.getItem('ourdocs.active-preferences');
  #|      if (!owner || event.key !== 'ourdocs.preferences:' + owner || !event.newValue) return;
  #|      const { appearance, timezone, language } = JSON.parse(event.newValue);
  #|      root.dataset.appearance = appearance;
  #|      window[Symbol.for('ourdocs.timezone')] = timezone;
  #|      document.querySelector('meta[name="color-scheme"]')?.setAttribute('content', appearance === 'system' ? 'light dark' : appearance);
  #|      apply();
  #|      changed(language, appearance);
  #|    } catch {}
  #|  };
  #|  document.addEventListener('ourdocs:language', onLanguage);
  #|  media.addEventListener('change', apply);
  #|  window.addEventListener('storage', onStorage);
  #|  apply();
  #|  return () => {
  #|    document.removeEventListener('ourdocs:language', onLanguage);
  #|    media.removeEventListener('change', apply);
  #|    window.removeEventListener('storage', onStorage);
  #|  };
  #| }

///|
suberror PreferenceBinding {
  PreferenceBinding(@rabbita.Emit[(String, String)])
}

///|
fn load_preferences(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is PreferenceBinding(emit) else { return None }
  let mut tagger = emit
  let stop = listen_preferences((language, appearance) => {
    scheduler.add(tagger((language, appearance)))
  })
  Some({
    unload: _ => stop(),
    update_tagger: payload => {
      if payload is PreferenceBinding(updated) {
        tagger = updated
      }
    },
  })
}
