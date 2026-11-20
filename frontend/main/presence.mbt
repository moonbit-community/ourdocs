///|
priv struct PresencePerson {
  id : String
  name : String
  color : Int32?
  windows : Int32
}

///|
fn presence_avatar(person : PresencePerson, layer? : Int32) -> @html.Html {
  let color = person.color.map(color => " presence-color-" + color.to_string())
  let attrs = Attrs::build().aria_hidden("true")
  span(
    class="presence-avatar" + color.unwrap_or(""),
    attrs=if layer is Some(layer) {
      attrs.style("z-index", layer.to_string())
    } else {
      attrs
    },
    person.name
    .iter()
    .next()
    .map(char => char.to_string().to_upper())
    .unwrap_or("?"),
  )
}

///|
fn presence_stack(people : Array[PresencePerson]) -> @html.Html {
  let visible = people.length().min(3)
  let overflow = people.length() - visible
  span(
    class="presence-stack",
    attrs=Attrs::build().aria_hidden("true"),
    [
      ..people[:visible].mapi((index, person) => {
        presence_avatar(person, layer=visible - index)
      }),
      if overflow > 0 {
        span(class="presence-overflow", "+" + overflow.to_string())
      } else {
        nothing
      },
    ],
  )
}

///|
fn presence_person(
  person : PresencePerson,
  language : String,
  self_user : String,
) -> @html.Html {
  let name = if person.id != "" && person.id == self_user {
    @i18n.text(language, "presence.you", params={ "name": person.name })
  } else {
    person.name
  }
  @html.li(
    class="presence-person",
    attrs=Attrs::build()
      .data_set("presence-user", person.id)
      .data_set("presence-windows", person.windows.to_string()),
    [
      presence_avatar(person),
      span(class="presence-name", name),
      if person.windows > 1 {
        span(
          class="presence-windows",
          @i18n.text(language, "presence.windows", count=person.windows),
        )
      } else {
        nothing
      },
    ],
  )
}

///|
fn presence_view(
  doc : Document,
  saved : LiveView,
  language : String,
  self_user : String,
) -> @html.Html {
  let order = []
  let members : Map[String, PresencePerson] = Map([])
  if saved.connection != "offline" {
    for entry in saved.members {
      match members.get(entry.user_id) {
        Some(person) =>
          members[entry.user_id] = { ..person, windows: person.windows + 1, }
        None => {
          order.push(entry.user_id)
          members[entry.user_id] = {
            id: entry.user_id,
            name: entry.name,
            color: Some(entry.color),
            windows: 1,
          }
        }
      }
    }
  }
  let author_id = doc.author_id.unwrap_or("")
  let author : PresencePerson = members
    .get(author_id)
    .unwrap_or({
      id: author_id,
      name: doc.author,
      color: doc.author_id.map(@sync.member_color),
      windows: 0,
    })
  let contributors = saved.contributors.people.map(person => {
    members
    .get(person.id)
    .unwrap_or({
      id: person.id,
      name: person.name,
      color: Some(@sync.member_color(person.id)),
      windows: 0,
    })
  })
  let credits = [author, ..contributors]
  let credited = Set::from_array(credits.map(person => person.id))
  let viewers = order.filter_map(id => {
    if credited.contains(id) {
      None
    } else {
      members.get(id)
    }
  })
  let label = @i18n.text(language, "presence.label")
  let summary = if saved.connection == "offline" {
    @i18n.text(language, "presence.offline")
  } else if members.is_empty() {
    @i18n.text(language, "presence.connecting")
  } else {
    @i18n.text(language, "presence.count", count=members.length())
  }
  let panel = "document-presence-panel"
  div(
    class="document-presence",
    attrs=Attrs::build().data_set("document-presence", ""),
    [
      button(
        class="presence-trigger",
        type_="button",
        attrs=Attrs::build()
          .aria_label(label)
          .attribute("popovertarget", panel)
          .aria_controls(panel)
          .aria_expanded("false")
          .data_set("presence-count", members.length().to_string()),
        presence_stack(credits),
      ),
      div(
        id=panel,
        class="presence-panel",
        attrs=Attrs::build()
          .popover("auto")
          .aria_label(label + " · " + summary)
          .role("group")
          .tabindex(0),
        [
          p(
            class="presence-panel-heading",
            @i18n.text(language, "presence.author"),
          ),
          @html.ul([presence_person(author, language, self_user)]),
          ..if contributors.is_empty() {
            []
          } else {
            [
              p(
                class="presence-panel-heading",
                @i18n.text(language, "presence.contributors"),
              ),
              @html.ul(
                contributors.map(person => {
                  presence_person(person, language, self_user)
                }),
              ),
            ]
          },
          p(
            class="presence-panel-heading",
            @i18n.text(language, "presence.viewers"),
          ),
          if viewers.is_empty() {
            p(
              class="presence-empty",
              if members.is_empty() {
                summary
              } else {
                @i18n.text(language, "presence.noOtherViewers")
              },
            )
          } else {
            @html.ul(
              viewers.map(person => presence_person(person, language, self_user)),
            )
          },
        ],
      ),
    ],
  )
}

///|
suberror PresenceBinding {
  PresenceBinding
}

///|
fn load_presence_binding(_ : Error, _ : &@cmd.Scheduler) -> @sub.RunningSub? {
  let stop = attach_presence()
  Some({ unload: _ => stop(), update_tagger: _ => (), })
}

///|
extern "js" fn attach_presence() -> () -> Unit =
  #|() => {
  #| const abort=new AbortController(),options={signal:abort.signal};
  #| const native=typeof HTMLElement.prototype.showPopover==='function';
  #| const anchor=CSS.supports('top','anchor(bottom)')&&CSS.supports('position-try-fallbacks','flip-block');
  #| const group=()=>document.querySelector('[data-document-presence]');
  #| const opened=panel=>native?panel.matches(':popover-open'):panel.hasAttribute('data-open');
  #| let hover=null,timer=0;
  #| const cancel=()=>clearTimeout(timer);
  #| const position=(trigger,panel)=>{
  #|   if(anchor)return;
  #|   const rect=trigger.getBoundingClientRect(),box=panel.getBoundingClientRect(),gap=6;
  #|   panel.style.left=`${Math.max(8,Math.min(rect.left,innerWidth-box.width-8))}px`;
  #|   panel.style.top=`${Math.max(8,rect.bottom+gap+box.height<=innerHeight-8?rect.bottom+gap:rect.top-gap-box.height)}px`;
  #| };
  #| const display=(trigger,panel,open)=>{
  #|   if(native){if(open)panel.showPopover({source:trigger});else panel.hidePopover();}
  #|   else{panel.toggleAttribute('data-open',open);trigger.setAttribute('aria-expanded',String(open));}
  #|   if(open)position(trigger,panel);
  #| };
  #| document.addEventListener('pointerover',event=>{
  #|   const owner=group();if(event.pointerType==='touch'||!owner?.contains(event.target))return;
  #|   cancel();
  #|   const trigger=event.target.closest('.presence-trigger'),panel=owner.querySelector('.presence-panel');
  #|   if(trigger&&!opened(panel))timer=setTimeout(()=>{if(trigger.isConnected&&!opened(panel)){hover=panel;display(trigger,panel,true);}},120);
  #| },options);
  #| document.addEventListener('pointerout',event=>{
  #|   const owner=group();if(!owner?.contains(event.target)||owner.contains(event.relatedTarget))return;
  #|   cancel();
  #|   const trigger=owner.querySelector('.presence-trigger'),panel=owner.querySelector('.presence-panel');
  #|   if(hover===panel&&!panel.contains(document.activeElement))timer=setTimeout(()=>{if(panel.isConnected&&hover===panel&&opened(panel)){hover=null;display(trigger,panel,false);}},180);
  #| },options);
  #| document.addEventListener('click',event=>{
  #|   const owner=group();if(!owner)return;
  #|   const trigger=owner.querySelector('.presence-trigger'),panel=owner.querySelector('.presence-panel');
  #|   if(trigger.contains(event.target)){
  #|     cancel();
  #|     if(hover===panel&&opened(panel)){event.preventDefault();hover=null;return;}
  #|     if(!native){event.preventDefault();display(trigger,panel,!opened(panel));}
  #|   }else if(!native&&!owner.contains(event.target)&&opened(panel)){hover=null;display(trigger,panel,false);}
  #| },options);
  #| document.addEventListener('toggle',event=>{
  #|   const panel=event.target;if(!panel.matches?.('.presence-panel'))return;
  #|   const trigger=panel.parentElement.querySelector('.presence-trigger'),open=opened(panel);
  #|   trigger.setAttribute('aria-expanded',String(open));
  #|   if(open)position(trigger,panel);else if(hover===panel)hover=null;
  #| },{...options,capture:true});
  #| document.addEventListener('keydown',event=>{
  #|   const owner=group(),panel=owner?.querySelector('.presence-panel');
  #|   if(event.key!=='Escape'||!panel||!opened(panel)||(!hover&&!owner.contains(event.target)))return;
  #|   const trigger=owner.querySelector('.presence-trigger'),inside=panel.contains(document.activeElement);
  #|   event.preventDefault();event.stopPropagation();cancel();hover=null;display(trigger,panel,false);
  #|   if(inside)trigger.focus({preventScroll:true});
  #| },{...options,capture:true});
  #| const refresh=()=>{const owner=group(),panel=owner?.querySelector('.presence-panel');if(panel&&opened(panel))position(owner.querySelector('.presence-trigger'),panel);};
  #| if(!anchor){window.addEventListener('resize',refresh,options);window.addEventListener('scroll',refresh,{...options,capture:true,passive:true});}
  #| return()=>{cancel();abort.abort();};
  #| }
