///|
#derive(Eq, FromJson)
priv struct MentionProfileDetails {
  name : String
  handle : String
  has_avatar : Bool
  access : String
}

///|
#derive(Eq)
priv struct MentionProfileCard {
  ticket : Int32
  person : String
  label : String
  details : MentionProfileDetails?
  unavailable : Bool
}

///|
priv enum MentionProfileMsg {
  InspectMention(String, String)
  MentionProfileLoaded(Int32, Response)
}

///|
priv suberror MentionProfileBinding {
  MentionProfileBinding(String, Bool, @rabbita.Emit[MentionProfileMsg])
}

///|
// The editor keeps pointer ownership for drag selection. Observe interest
// without canceling its events or placing focus in the floating card.
extern "js" fn watch_mention_profile(
  id : String,
  comment_authors : Bool,
  inspect : (String, String) -> Unit,
) -> () -> Unit =
  #|(id,commentAuthors,inspect)=>{
  #|  const abort=new AbortController(), options={capture:true,signal:abort.signal};
  #|  const panel=()=>document.getElementById(`${id}-mention-profile`);
  #|  const selector=commentAuthors?'[data-comment-author]':'[data-mention-id][data-mention-user]';
  #|  const personId=node=>commentAuthors?node.dataset.commentAuthor:node.dataset.mentionUser;
  #|  let editor, active, pending, touch, timer, frame, attach;
  #|  const mention=node=>{const candidate=node?.closest?.(selector);return editor?.contains(candidate)?candidate:null;};
  #|  const inCard=node=>node instanceof Node&&panel()?.contains(node);
  #|  const focusedTrigger=node=>mention(node) ??
  #|    (commentAuthors&&editor?.contains(node)&&node?.matches('.comment-row:focus-visible')?node.querySelector(selector):null);
  #|  const hide=()=>{
  #|    clearTimeout(timer);pending=null;
  #|    if(!active)return;
  #|    active.trigger.removeAttribute('aria-describedby');active=null;
  #|    const card=panel();
  #|    if(card?.hidePopover&&card.matches(':popover-open'))card.hidePopover();
  #|    card?.removeAttribute('data-positioned');inspect('','');
  #|  };
  #|  const place=()=>{
  #|    if(!active)return;
  #|    const node=active.element, card=panel();
  #|    if(!node.isConnected||node.dataset.mentionId!==active.id||personId(node)!==active.person){hide();return;}
  #|    if(!card)return;
  #|    if(commentAuthors&&(!editor.open||node.closest('[inert]'))){hide();return;}
  #|    if(card.showPopover&&card.hasAttribute('popover')&&!card.matches(':popover-open'))card.showPopover();
  #|    const anchor=commentAuthors?(node.querySelector('.presence-avatar')??node):node;
  #|    const r=anchor.getBoundingClientRect(), viewport=window.visualViewport, pad=8, gap=6;
  #|    let x=viewport?.offsetLeft??0, y=viewport?.offsetTop??0;
  #|    let right=x+(viewport?.width??innerWidth), bottom=y+(viewport?.height??innerHeight);
  #|    if(commentAuthors){
  #|      const scrollport=node.closest('.comments-body')?.getBoundingClientRect();
  #|      if(scrollport&&(r.bottom<=scrollport.top||r.top>=scrollport.bottom)){hide();return;}
  #|      if(!card.showPopover){
  #|        const frame=editor.getBoundingClientRect();
  #|        x=Math.max(x,frame.left);y=Math.max(y,frame.top);
  #|        right=Math.min(right,frame.right);bottom=Math.min(bottom,frame.bottom);
  #|      }
  #|    }
  #|    card.style.maxWidth=`${Math.max(0,right-x-2*pad)}px`;
  #|    if(r.bottom<y||r.top>bottom||r.right<x||r.left>right){hide();return;}
  #|    const top=r.bottom+gap+card.offsetHeight<=bottom-pad?r.bottom+gap:r.top-gap-card.offsetHeight;
  #|    card.style.left=`${Math.max(x+pad,Math.min(r.left,right-card.offsetWidth-pad))}px`;
  #|    card.style.top=`${Math.max(y+pad,top)}px`;
  #|    card.dataset.positioned='';active.trigger.setAttribute('aria-describedby',card.id);
  #|  };
  #|  const schedule=()=>{cancelAnimationFrame(frame);frame=requestAnimationFrame(place);};
  #|  const show=(element,wait=260,trigger=element)=>{
  #|    clearTimeout(timer);pending=element;
  #|    if(active?.element===element){schedule();return;}
  #|    timer=setTimeout(()=>{
  #|      if(!element.isConnected||pending!==element)return;
  #|      active?.trigger.removeAttribute('aria-describedby');
  #|      const person=personId(element);
  #|      active={element,trigger,person,id:element.dataset.mentionId};
  #|      const label=commentAuthors?element.querySelector('strong')?.textContent??'':element.textContent.slice(1);
  #|      inspect(person,label);schedule();
  #|    },wait);
  #|  };
  #|  const leave=()=>{
  #|    const focused=focusedTrigger(document.activeElement);
  #|    if(focused){show(focused,0,document.activeElement);return;}
  #|    clearTimeout(timer);pending=null;timer=setTimeout(hide,220);
  #|  };
  #|  const pointer=(event)=>event.pointerType!=='touch'&&!event.buttons;
  #|  document.addEventListener('pointerover',event=>{
  #|    if(!pointer(event))return;
  #|    if(inCard(event.target)){clearTimeout(timer);pending=null;return;}
  #|    const target=mention(event.target);
  #|    if(target&&target!==mention(event.relatedTarget))show(target);
  #|  },options);
  #|  document.addEventListener('pointerout',event=>{
  #|    if(!pointer(event))return;
  #|    const from=mention(event.target), to=mention(event.relatedTarget);
  #|    if(!to&&!inCard(event.relatedTarget)&&(from||inCard(event.target)))leave();
  #|  },options);
  #|  document.addEventListener('pointerdown',event=>{
  #|    if(inCard(event.target))return;
  #|    const target=event.pointerType==='touch'&&mention(event.target);
  #|    touch=target?{target,x:event.clientX,y:event.clientY,id:event.pointerId}:null;
  #|    hide();
  #|  },options);
  #|  document.addEventListener('pointerup',event=>{
  #|    const tap=touch;touch=null;
  #|    if(tap?.id===event.pointerId&&event.isPrimary&&Math.hypot(event.clientX-tap.x,event.clientY-tap.y)<6&&mention(document.elementFromPoint(event.clientX,event.clientY))===tap.target)show(tap.target,0);
  #|  },options);
  #|  document.addEventListener('pointercancel',()=>{touch=null;},options);
  #|  document.addEventListener('focusin',event=>{const target=focusedTrigger(event.target);if(target&&!target.hasAttribute('data-mention-highlight'))show(target,0,event.target);else if(!inCard(event.target)&&!touch)hide();},options);
  #|  window.addEventListener('keydown',event=>{
  #|    if(event.key==='Escape'&&(active||pending)){
  #|      // Close this card without asking the editor chrome to restore focus.
  #|      event.preventDefault();event.stopPropagation();hide();
  #|    }else if(active&&event.target===editor&&!event.isComposing)hide();
  #|  },options);
  #|  window.addEventListener('blur',hide,options);
  #|  window.addEventListener('scroll',schedule,options);
  #|  window.addEventListener('resize',schedule,options);
  #|  window.visualViewport?.addEventListener('scroll',schedule,options);
  #|  window.visualViewport?.addEventListener('resize',schedule,options);
  #|  const makeReachable=node=>{
  #|    if(node.nodeType!==Node.ELEMENT_NODE)return;
  #|    if(node.matches(selector))node.tabIndex=0;
  #|    node.querySelectorAll(selector).forEach(mention=>{mention.tabIndex=0;});
  #|  };
  #|  const changes=new MutationObserver(records=>{
  #|    if(!commentAuthors)for(const record of records)for(const node of record.addedNodes)makeReachable(node);
  #|    if(active)schedule();
  #|  });
  #|  const size=new ResizeObserver(()=>{if(active)schedule();});
  #|  const mount=()=>{
  #|    editor=document.getElementById(id);
  #|    if(!editor){attach=requestAnimationFrame(mount);return;}
  #|    if(!commentAuthors)makeReachable(editor);changes.observe(editor,{childList:true,subtree:true,attributes:true,attributeFilter:commentAuthors?['open','inert','data-comment-author']:['data-mention-id','data-mention-user']});
  #|    const card=panel();if(card)size.observe(card);
  #|  };
  #|  mount();
  #|  return()=>{abort.abort();changes.disconnect();size.disconnect();clearTimeout(timer);cancelAnimationFrame(frame);cancelAnimationFrame(attach);};
  #|}

///|
fn load_mention_profile(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is MentionProfileBinding(id, comment_authors, emit) else {
    return None
  }
  let mut emit = emit
  let stop = watch_mention_profile(id, comment_authors, (person, label) => {
    scheduler.add(emit(InspectMention(person, label)))
  })
  Some({
    unload: _ => stop(),
    update_tagger: value => {
      if value is MentionProfileBinding(_, _, next) {
        emit = next
      }
    },
  })
}

///|
fn mention_profile_card(
  editor : String,
  document : String,
  owner : String,
  language : @rabbita.Val[String],
  comment_authors~ : Bool = false,
) -> @rabbita.Val[@html.Html] {
  let profile_path = "/api/documents/" + encoded(document) + "/mention-people/"
  let (state, _) = @rabbita.create_state_with_init(
    init=_ => {
      (
        { ticket: 0, person: "", label: "", details: None, unavailable: false, },
        @rabbita.none,
      )
    },
    update=(state : MentionProfileCard, msg, emit) => {
      match msg {
        InspectMention(person, label) if person != state.person => {
          let ticket = state.ticket + 1
          (
            { ticket, person, label, details: None, unavailable: false, },
            if person.is_empty() {
              @rabbita.none
            } else {
              request(
                profile_path + encoded(person),
                "GET",
                Json::null(),
                emit.map(response => MentionProfileLoaded(ticket, response)),
                owner~,
              )
            },
          )
        }
        MentionProfileLoaded(ticket, response) if ticket == state.ticket => {
          let details : MentionProfileDetails? = if response.status == 200 {
            Some(@json.from_json(response.data)) catch {
              _ => None
            }
          } else {
            None
          }
          ({ ..state, details, unavailable: details is None, }, @rabbita.none)
        }
        _ => (state, @rabbita.none)
      }
    },
    subscriptions=(_, emit) => {
      @sub.custom_sub(
        "mention-profile:" + editor,
        Local,
        MentionProfileBinding(editor, comment_authors, emit),
        @sub.SubLoader(load_mention_profile),
      )
    },
  )
  state.view2(language, (state, language) => {
    let name = state.details.map(details => details.name).unwrap_or(state.label)
    let access_label = match state.details.map(details => details.access) {
      Some("invited") => "mention.profileInvited"
      Some("shared") => "mention.profileShared"
      _ => ""
    }
    let attrs = Attrs::build().role("tooltip")
    div(
      id=editor + "-mention-profile",
      class=if comment_authors {
        "comment-author-profile"
      } else {
        "mention-profile"
      },
      attrs=if comment_authors {
        attrs.attribute("popover", "manual")
      } else {
        attrs
      },
      [
        if state.details is Some({ has_avatar: true, .. }) {
          @html.img(
            class="presence-avatar",
            src=profile_path + encoded(state.person) + "/avatar",
            alt="",
          )
        } else {
          presence_avatar({ id: state.person, name, color: None, windows: 1, })
        },
        div(class="mention-profile-copy", [
          span(class="mention-profile-name", name),
          span(
            class="mention-profile-handle",
            match state.details {
              Some(details) => "@" + details.handle
              None if state.unavailable =>
                @i18n.text(language, "mention.profileUnavailable")
              None => ""
            },
          ),
          if access_label.is_empty() {
            nothing
          } else {
            span(
              class="mention-profile-access",
              @i18n.text(language, access_label),
            )
          },
        ]),
      ],
    )
  })
}
