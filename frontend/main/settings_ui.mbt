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
fn setting_input(
  id : String,
  label_text : String,
  value : String,
  change : @rabbita.Emit[String],
  password~ : Bool = false,
  autocomplete~ : String = "off",
  maxlength~ : Int32 = 80,
  read_only~ : Bool = false,
) -> @html.Html {
  div(class="settings-field", [
    label(for_=id, label_text),
    input(
      id~,
      name=id,
      value~,
      maxlength~,
      read_only~,
      required=password,
      input_type=if password { Password } else { Text },
      auto_complete=autocomplete,
      on_input=change,
    ),
  ])
}

///|
fn choice_picker(
  id : String,
  label_text : String,
  value : String,
  options : Array[(String, String)],
  change : @rabbita.Emit[String],
  search~ : String = "",
  query? : @rabbita.Emit[String],
  search_label~ : String = "",
) -> @html.Html {
  let selected = options
    .iter()
    .find_first(entry => entry.0 == value)
    .map(entry => entry.1)
    .unwrap_or(value)
  let visible = options
    .filter(entry => {
      search.is_empty() || entry.1.to_lower().contains(search.to_lower())
    })
    .iter()
    .take(80)
    .to_array()
  div(class="settings-field settings-picker", [
    label(id=id + "-label", for_=id + "-trigger", label_text),
    button(
      type_="button",
      id=id + "-trigger",
      class="settings-picker-trigger",
      style=["anchor-name:--" + id],
      attrs=Attrs::build()
        .attribute("commandfor", id + "-panel")
        .attribute("command", "toggle-popover")
        .aria_haspopup("listbox")
        .aria_controls(id + "-list")
        .aria_labelledby(id + "-label " + id + "-value"),
      [span(id=id + "-value", selected), icon("chevron-down")],
    ),
    div(
      id=id + "-panel",
      class="settings-picker-panel",
      style=["position-anchor:--" + id],
      attrs=Attrs::build().popover("auto").attribute("data-settings-picker", id),
      [
        if query is Some(query) {
          input(
            class="settings-picker-search",
            value=search,
            placeholder=search_label,
            on_input=query,
            attrs=Attrs::build().aria_label(search_label),
          )
        } else {
          nothing
        },
        div(
          id=id + "-list",
          class="settings-picker-options",
          attrs=Attrs::build().role("listbox").aria_labelledby(id + "-label"),
          visible.map(entry => {
            button(
              type_="button",
              class="settings-picker-option",
              on_click=change(entry.0),
              attrs=Attrs::build()
                .role("option")
                .aria_selected((value == entry.0).to_string()),
              [
                span(entry.1),
                if value == entry.0 {
                  icon("check")
                } else {
                  nothing
                },
              ],
            )
          }),
        ),
        if visible.is_empty() {
          p(class="settings-picker-empty", search_label)
        } else {
          nothing
        },
      ],
    ),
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
suberror PickerBinding {
  PickerBinding
}

///|
fn load_picker_ui(
  _payload : Error,
  _scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  let stop = listen_picker_ui()
  Some({ unload: _ => stop(), update_tagger: _ => (), })
}

///|
extern "js" fn listen_picker_ui() -> () -> Unit =
  #|()=>{
  #| const controller=new AbortController(),signal=controller.signal,on=(type,fn,opts={})=>document.addEventListener(type,fn,{...opts,signal});
  #| const owner=p=>document.getElementById(p.dataset.settingsPicker+'-trigger'),isOpen=p=>'showPopover'in p?p.matches(':popover-open'):p.hasAttribute('data-open');
  #| const options=p=>[...p.querySelectorAll('[role=option]')];
  #| const hide=p=>{if('hidePopover'in p&&isOpen(p))p.hidePopover();else p.removeAttribute('data-open');owner(p)?.setAttribute('aria-expanded','false');};
  #| const position=p=>{if(CSS.supports('top:anchor(bottom)'))return;const r=owner(p).getBoundingClientRect(),w=p.offsetWidth,h=p.offsetHeight;p.style.left=Math.max(8,Math.min(innerWidth-w-8,r.left))+'px';p.style.top=Math.max(8,Math.min(innerHeight-h-8,r.bottom+4))+'px';};
  #| on('toggle',e=>{if(!(e.target instanceof Element)||!e.target.matches('[data-settings-picker]'))return;const p=e.target;owner(p)?.setAttribute('aria-expanded',String(e.newState==='open'));if(e.newState==='open')position(p);},{capture:true});
  #| on('click',e=>{const t=e.target instanceof Element?e.target:null;if(!t)return;const p=t.closest('[data-settings-picker]');if(p&&t.closest('[role=option]')){hide(p);owner(p)?.focus({preventScroll:true});return;}const trigger=t.closest('.settings-picker-trigger');if(trigger){const target=document.getElementById(trigger.getAttribute('commandfor'));if(!target)return;if(!('commandForElement'in HTMLButtonElement.prototype)){e.preventDefault();if(isOpen(target))hide(target);else if('showPopover'in target)target.showPopover({source:trigger});else{target.setAttribute('data-open','');position(target);}}}else{for(const open of document.querySelectorAll('[data-settings-picker][data-open]'))if(!open.contains(t))hide(open);}},{capture:true});
  #| on('keydown',e=>{const t=e.target instanceof Element?e.target:null;if(!t)return;let p=t.closest('[data-settings-picker]');const trigger=t.closest('.settings-picker-trigger');if(trigger&&['ArrowDown','ArrowUp','Enter',' '].includes(e.key)){p=document.getElementById(trigger.getAttribute('commandfor'));if(!p)return;e.preventDefault();if(!isOpen(p)){if('showPopover'in p)p.showPopover({source:trigger});else{p.setAttribute('data-open','');position(p);}}const search=p.querySelector('input');(search||options(p).find(x=>x.getAttribute('aria-selected')==='true')||options(p)[0])?.focus();return;}if(!p)return;if(e.key==='Escape'){e.preventDefault();e.stopImmediatePropagation();hide(p);owner(p)?.focus();return;}if(['ArrowDown','ArrowUp','Home','End'].includes(e.key)){e.preventDefault();const list=options(p),at=list.indexOf(document.activeElement),index=e.key==='Home'?0:e.key==='End'?list.length-1:(at+(e.key==='ArrowUp'?-1:1)+list.length)%list.length;list[index]?.focus();}},{capture:true});
  #| const reposition=()=>{for(const p of document.querySelectorAll('[data-settings-picker]'))if(isOpen(p))position(p);};window.addEventListener('resize',reposition,{signal});window.addEventListener('scroll',reposition,{signal,capture:true});
  #| return()=>controller.abort();
  #| }
