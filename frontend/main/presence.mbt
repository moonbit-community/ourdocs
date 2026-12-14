///|
#derive(Eq)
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
      attrs.style("z-index", layer.to_string()).data_set("tooltip", person.name)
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
  live~ : Bool = true,
) -> @html.Html {
  let name = if person.id != "" && person.id == self_user {
    @i18n.text(language, "presence.you", params={ "name": person.name })
  } else {
    person.name
  }
  @html.li(
    class="presence-person",
    attrs=if live {
      Attrs::build()
      .data_set("presence-user", person.id)
      .data_set("presence-windows", person.windows.to_string())
    } else {
      Attrs::build().data_set("document-credit-user", person.id)
    },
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
fn online_people(saved : LiveView, self_user : String) -> Array[PresencePerson] {
  guard saved.connection != "offline" else { return [] }
  let members : Map[String, PresencePerson] = Map([])
  for entry in saved.members {
    match members.get(entry.user_id) {
      Some(person) =>
        members[entry.user_id] = { ..person, windows: person.windows + 1, }
      None =>
        members[entry.user_id] = {
          id: entry.user_id,
          name: entry.name,
          color: Some(entry.color),
          windows: 1,
        }
    }
  }
  let others = members
    .values()
    .filter(person => person.id != self_user)
    .to_array()
  others.sort_by((a, b) => a.id.compare(b.id))
  guard !others.is_empty() else { return [] }
  if members.get(self_user) is Some(person) {
    others.push(person)
  }
  others
}

///|
fn presence_view(
  document_id : String,
  people : Array[PresencePerson],
  language : String,
  self_user : String,
) -> @html.Html {
  guard !people.is_empty() else { return nothing }
  let viewers = people.filter(person => person.id != self_user)
  let label = @i18n.text(language, "presence.label")
  let summary = @i18n.text(language, "presence.count", count=people.length())
  let trigger = "document-presence-trigger-" + document_id
  let panel = trigger + "-panel"
  div(
    class="document-presence",
    attrs=Attrs::build().data_set("document-presence", ""),
    [
      button(
        id=trigger,
        class="presence-trigger",
        type_="button",
        attrs=Attrs::build()
          .aria_label(label)
          .attribute("aria-description", summary)
          .attribute("popovertarget", panel)
          .aria_controls(panel)
          .aria_expanded("false")
          .data_set("presence-panel", panel)
          .data_set("presence-count", people.length().to_string()),
        presence_stack(viewers),
      ),
      div(
        id=panel,
        class="ui-overlay-panel presence-panel",
        attrs=Attrs::build()
          .popover("auto")
          .aria_label(label + " · " + summary)
          .role("group")
          .tabindex(0),
        [
          p(
            class="presence-panel-heading",
            @i18n.text(language, "presence.viewers"),
          ),
          @html.ul(
            people.map(person => presence_person(person, language, self_user)),
          ),
        ],
      ),
    ],
  )
}

///|
let document_info_id = "document-info-dialog"

///|
fn document_info_action(id : String, language : String) -> @html.Html {
  let dialog = document_info_id + "-" + id
  button(
    type_="button",
    class="document-action-item",
    attrs=Attrs::build().aria_haspopup("dialog").aria_controls(dialog),
    on_click=@modal.show(dialog, opener="reader-actions-trigger"),
    [icon("document"), span(@i18n.text(language, "documents.info"))],
  )
}

///|
fn document_info_view(
  id : String,
  doc : Document,
  contributors : DocumentContributors,
  language : String,
  self_user : String,
) -> @html.Html {
  let dialog = document_info_id + "-" + id
  let heading = dialog + "-heading"
  let author : PresencePerson = {
    id: doc.author_id.unwrap_or(""),
    name: doc.author,
    color: doc.author_id.map(@sync.member_color),
    windows: 0,
  }
  @modal.view(
    dialog,
    class="ui-modal-confirm document-info",
    attrs=Attrs::build().aria_labelledby(heading),
    fallback_focus="document-heading",
    [
      h2(id=heading, @i18n.text(language, "documents.info")),
      @html.h3(@i18n.text(language, "documents.infoAuthor")),
      @html.ul([presence_person(author, language, self_user, live=false)]),
      @html.h3(@i18n.text(language, "documents.infoContributors")),
      if contributors.people.is_empty() {
        p(@i18n.text(language, "documents.infoNoContributors"))
      } else {
        @html.ul(
          contributors.people.map(person => {
            presence_person(
              {
                id: person.id,
                name: person.name,
                color: Some(@sync.member_color(person.id)),
                windows: 0,
              },
              language,
              self_user,
              live=false,
            )
          }),
        )
      },
      form(method_="dialog", class="ui-modal-actions", [
        button(
          type_="submit",
          class="secondary-button",
          autofocus=true,
          @i18n.text(language, "action.close"),
        ),
      ]),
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
  #| const opened=panel=>native?panel.matches(':popover-open'):panel.hasAttribute('data-open');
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
  #| if (!native) document.addEventListener('click', event => {
  #|   const trigger = event.target.closest?.('.presence-trigger');
  #|   const target = trigger && document.getElementById(trigger.dataset.presencePanel);
  #|   for (const panel of document.querySelectorAll('.presence-panel[data-open]')) {
  #|     if (panel !== target && !panel.contains(event.target)) {
  #|       display(panel.parentElement.querySelector('.presence-trigger'), panel, false);
  #|     }
  #|   }
  #|   if (target) display(trigger, target, !opened(target));
  #| }, options);
  #| document.addEventListener('toggle',event=>{
  #|   const panel=event.target;if(!panel.matches?.('.presence-panel'))return;
  #|   const trigger=panel.parentElement?.querySelector('.presence-trigger'),open=opened(panel);
  #|   if (!trigger) return;
  #|   trigger.setAttribute('aria-expanded',String(open));
  #|   if(open)position(trigger,panel);
  #| },{...options,capture:true});
  #| document.addEventListener('keydown',event=>{
  #|   const owner=event.target.closest?.('[data-document-presence]');
  #|   const panel=owner?.querySelector('.presence-panel');
  #|   if(event.key!=='Escape'||!panel||!opened(panel)||!owner.contains(event.target))return;
  #|   const trigger=owner.querySelector('.presence-trigger'),inside=panel.contains(document.activeElement);
  #|   event.preventDefault();event.stopPropagation();display(trigger,panel,false);
  #|   if(inside)trigger.focus({preventScroll:true});
  #| },{...options,capture:true});
  #| const refresh=()=>{for(const panel of document.querySelectorAll('.presence-panel')){if(opened(panel))position(panel.parentElement.querySelector('.presence-trigger'),panel);}};
  #| if(!anchor){window.addEventListener('resize',refresh,options);window.addEventListener('scroll',refresh,{...options,capture:true,passive:true});}
  #| return()=>abort.abort();
  #| }
