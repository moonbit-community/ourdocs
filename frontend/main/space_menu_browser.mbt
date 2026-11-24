///|
suberror SpaceMenuBinding {
  SpaceMenuBinding(@rabbita.Emit[SpaceMenuMsg])
}

///|
fn load_space_menu(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is SpaceMenuBinding(emit) else { return None }
  let mut tagger = emit
  let sort_stop = listen_sortable_list(
    "spaces",
    (id, _, before, _) => scheduler.add(tagger(MoveSpace(id, before))),
    (_, _, _) => (),
    _ => (),
    (_, _) => true,
  )
  let stop = listen_space_menu((id, before) => {
    scheduler.add(tagger(MoveSpace(id, before)))
  })
  Some({
    unload: _ => {
      stop()
      sort_stop()
    },
    update_tagger: payload => {
      if payload is SpaceMenuBinding(updated) {
        tagger = updated
      }
    },
  })
}

///|
fn settle_space_reorder(id : String) -> Unit {
  settle_sortable("spaces", id)
}

///|
/// Browser interop owns pointer capture, native popovers, geometry and focus.
/// MoonBit owns the space order, authorization and persistence.
extern "js" fn listen_space_menu(
  reorder : (String, String) -> Unit,
) -> () -> Unit =
  #|move => {
  #| const controller=new AbortController(), signal=controller.signal;
  #| const on=(target,type,handler,options={})=>target.addEventListener(type,handler,{...options,signal});
  #| const panel=()=>document.getElementById('space-switcher-panel'), trigger=()=>document.getElementById('space-switcher');
  #| const native='showPopover' in HTMLElement.prototype;
  #| const anchored=native&&CSS.supports('(bottom:anchor(top)) and (position-try-fallbacks:flip-block)');
  #| const open=()=>{const p=panel();return !!p&&(native?p.matches(':popover-open'):p.hasAttribute('data-open'));};
  #| let enter=false;
  #| const items=()=>[...(panel()?.querySelectorAll('a[href],button:not(.space-reorder-grip):not(:disabled)')||[])];
  #| const position=()=>{
  #|  if(anchored||!open())return;const p=panel(),t=trigger();if(!p||!t)return;
  #|  p.dataset.positioning='fallback';
  #|  const r=t.getBoundingClientRect(),w=p.offsetWidth,h=p.offsetHeight,style=getComputedStyle(p);
  #|  const inset=parseFloat(style.getPropertyValue('--space-menu-inset')),gap=parseFloat(style.getPropertyValue('--space-menu-gap'));
  #|  const {clientWidth,clientHeight}=document.documentElement, below=r.bottom+gap,above=r.top-gap-h;
  #|  p.style.left=Math.max(inset,Math.min(clientWidth-w-inset,r.right-w))+'px';
  #|  p.style.top=(above>=inset?above:below+h<=clientHeight-inset?below:inset)+'px';
  #| };
  #| const close=(restore=false)=>{const p=panel();if(!p||!open())return;if(restore)trigger()?.focus({preventScroll:true});if(native)p.hidePopover();else p.removeAttribute('data-open');trigger()?.setAttribute('aria-expanded','false');if(restore)trigger()?.focus({preventScroll:true});};
  #| const show=(keyboard=false)=>{const p=panel();if(!p)return;enter=keyboard;if(native){p.showPopover({source:trigger()});if(keyboard){(keyboard==='last'?items().at(-1):items()[0])?.focus({preventScroll:true});enter=false;}}else{p.setAttribute('data-open','');trigger()?.setAttribute('aria-expanded','true');position();if(keyboard)(keyboard==='last'?items().at(-1):items()[0])?.focus();enter=false;}};
  #| on(document,'toggle',e=>{if(e.target!==panel())return;const isOpen=e.newState==='open';trigger()?.setAttribute('aria-expanded',String(isOpen));if(isOpen){position();if(enter)(enter==='last'?items().at(-1):items()[0])?.focus({preventScroll:true});enter=false;}},{capture:true});
  #| on(document,'click',e=>{
  #|  const target=e.target instanceof Element?e.target:null;if(!target)return;
  #|  if(target.closest('#space-switcher')){enter=e.detail===0;if(!native||!('commandForElement' in HTMLButtonElement.prototype)){e.preventDefault();open()?close(true):show(enter);}return;}
  #|  if(target.closest('#space-switcher-panel a,#space-switcher-panel .space-menu-footer button'))close(false);
  #|  else if(!native&&open()&&!target.closest('#space-switcher-panel'))close(false);
  #| },{capture:true});
  #| on(document,'focusin',e=>{if(open()&&!panel()?.contains(e.target)&&!trigger()?.contains(e.target))close(false);});
  #| on(document,'keydown',e=>{
  #|  if(e.key==='Escape'&&open()){e.preventDefault();e.stopImmediatePropagation();close(true);return;}
  #|  const target=e.target instanceof Element?e.target:null;if(!target)return;
  #|  if(target.closest('#space-switcher')&&['ArrowDown','ArrowUp'].includes(e.key)){e.preventDefault();show(e.key==='ArrowUp'?'last':true);if(open()){if(e.key==='ArrowUp')items().at(-1)?.focus();else items()[0]?.focus();}return;}
  #|  if(!open()||!panel()?.contains(target))return;
  #|  if(e.key==='Escape'){e.preventDefault();e.stopImmediatePropagation();close(true);return;}
  #|  if(['ArrowDown','ArrowUp','Home','End'].includes(e.key)){
  #|   e.preventDefault();const list=items(),index=list.indexOf(document.activeElement);const next=e.key==='Home'?0:e.key==='End'?list.length-1:(index+(e.key==='ArrowUp'?-1:1)+list.length)%list.length;list[next]?.focus();
  #|  }
  #| },{capture:true});
  #| on(document,'ourdocs:spaces-changed',()=>move('',''));
  #| on(window,'resize',position);on(window,'scroll',position,{capture:true,passive:true});
  #| return()=>{close(false);controller.abort();};
  #| }
