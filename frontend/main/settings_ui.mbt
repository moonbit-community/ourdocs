///|
fn settings_navigation(
  language : String,
  current : String,
  space_id~ : String = "",
) -> @html.Html {
  let links = if space_id.is_empty() {
    [
      ("/settings/profile", "settings.profile"),
      ("/settings/preferences", "settings.preferences"),
      ("/settings/security", "settings.security"),
    ]
  } else {
    [
      ("/spaces/" + space_id + "/settings", "settings.spaceGeneral"),
      ("/spaces/" + space_id + "/members", "spaces.members"),
    ]
  }
  nav(
    class="settings-tabs",
    attrs=Attrs::build().aria_label(@i18n.text(language, "settings.navigation")),
    links.map(entry => {
      a(
        href=entry.0,
        class=if current == entry.0 {
          "settings-tab selected"
        } else {
          "settings-tab"
        },
        attrs=Attrs::build().aria_current(
          if current == entry.0 {
            "page"
          } else {
            "false"
          },
        ),
        @i18n.text(language, entry.1),
      )
    }),
  )
}

///|
fn space_settings_page(
  language : String,
  space_id : String,
  tab : String,
  content : Array[@html.Html],
) -> @html.Html {
  section(
    class="workspace-content settings-page",
    [
      h1(@i18n.text(language, "settings.space")),
      p(class="settings-intro", @i18n.text(language, "settings.spaceHint")),
      settings_navigation(language, "/spaces/" + space_id + tab, space_id~),
      ..content,
    ],
  )
}

///|
fn setting_input(
  id : String,
  label_text : String,
  value : String,
  change : @rabbita.Emit[String],
  password~ : Bool = false,
  email~ : Bool = false,
  autocomplete~ : String = "off",
  maxlength~ : Int32 = 80,
  read_only~ : Bool = false,
  required~ : Bool = false,
  disabled~ : Bool = false,
  attrs~ : Attrs = Attrs::build(),
) -> @html.Html {
  div(class="settings-field", [
    label(for_=id, label_text),
    @text_field.view(
      value,
      change,
      size=@text_field.Standard,
      input_type=if password { Password } else if email { Email } else { Text },
      id~,
      name=id,
      maxlength~,
      read_only~,
      required=required || password,
      auto_complete=autocomplete,
      disabled~,
      attrs~,
    ),
  ])
}

///|
fn focus_settings_control(id : String) -> @rabbita.Cmd {
  @cmd.custom_cmd(_ => focus_settings_element(id), kind=@cmd.after_render)
}

///|
extern "js" fn focus_settings_element(id : String) -> Unit =
  #|id=>document.getElementById(id)?.focus()

///|
fn choice_picker(
  id : String,
  label_text : String,
  value : String,
  options : Array[(String, String)],
  change : @rabbita.Emit[String],
  search? : @select.Search,
) -> @html.Html {
  div(class="settings-field", [
    label(for_=id + "-trigger", label_text),
    @select.view(id + "-trigger", label_text, value, options, change, search?),
  ])
}

///|
suberror SettingsBinding {
  SettingsBinding(@rabbita.Emit[String], @rabbita.Emit[(String, String)])
}

///|
fn load_settings_ui(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is SettingsBinding(emit, preference) else { return None }
  let mut tagger = emit
  let mut preference_tagger = preference
  let stop = listen_settings_ui(data => scheduler.add(tagger(data)), (
    language,
    appearance,
  ) => scheduler.add(preference_tagger((language, appearance))))
  Some({
    unload: _ => stop(),
    update_tagger: payload => {
      if payload is SettingsBinding(updated, updated_preferences) {
        preference_tagger = updated_preferences
        tagger = updated
      }
    },
  })
}

///|
extern "js" fn listen_settings_ui(
  picked : (String) -> Unit,
  preference : (String, String) -> Unit,
) -> () -> Unit =
  #|(picked,preference)=>{
  #| const controller=new AbortController(),signal=controller.signal,on=(type,fn,opts={})=>document.addEventListener(type,fn,{...opts,signal});
  #| on('ourdocs:preferences-updated',event=>preference(event.detail.language,event.detail.appearance));
  #| on('change',async event=>{if(event.target?.id!=='avatar-file')return;const file=event.target.files?.[0];event.target.value='';if(!file)return;if(file.size>5*1024*1024||!['image/png','image/jpeg','image/webp'].includes(file.type)){picked('');return;}try{const bitmap=await createImageBitmap(file);try{const canvas=document.createElement('canvas');canvas.width=canvas.height=256;const side=Math.min(bitmap.width,bitmap.height);canvas.getContext('2d').drawImage(bitmap,(bitmap.width-side)/2,(bitmap.height-side)/2,side,side,0,0,256,256);if(!signal.aborted)picked(canvas.toDataURL('image/png'));}finally{bitmap.close();}}catch{if(!signal.aborted)picked('');}},{capture:true});
  #| return()=>controller.abort();
  #| }

///|
extern "js" fn timezone_options_json() -> String =
  #|()=>JSON.stringify(['system','UTC',...Intl.supportedValuesOf('timeZone')])

///|
extern "js" fn timezone_preview(zone : String, language : String) -> String =
  #|(zone,language)=>{try{return new Intl.DateTimeFormat(language,{timeZone:zone==='system'?undefined:zone,hour:'2-digit',minute:'2-digit',timeZoneName:'short'}).format(new Date());}catch{return '';}}

///|
