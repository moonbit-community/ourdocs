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
  let stop = listen_space_menu((id, before) => {
    scheduler.add(tagger(MoveSpace(id, before)))
  })
  Some({
    unload: _ => stop(),
    update_tagger: payload => {
      if payload is SpaceMenuBinding(updated) {
        tagger = updated
      }
    },
  })
}

///|
extern "js" fn settle_space_reorder(id : String) -> Unit =
  #|id => document.dispatchEvent(new CustomEvent('ourdocs:space-order-rendered', {detail:id}))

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
  #| const anchored=CSS.supports('top:anchor(bottom)');
  #| const open=()=>{const p=panel();return !!p&&(native?p.matches(':popover-open'):p.hasAttribute('data-open'));};
  #| let enter=false, drag=null, frame=0, pending=null, suppressClick=false;
  #| const rows=()=>[...(document.getElementById('space-options')?.children||[])].filter(el=>el.matches('.space-option-row'));
  #| const items=()=>[...(panel()?.querySelectorAll('a[href],button:not(.space-reorder-grip):not(:disabled)')||[])];
  #| const position=()=>{
  #|  if(anchored||!open())return;const p=panel(),t=trigger();if(!p||!t)return;
  #|  const r=t.getBoundingClientRect(),w=p.offsetWidth,h=p.offsetHeight;
  #|  p.style.left=Math.max(8,Math.min(innerWidth-w-8,r.left))+'px';
  #|  p.style.top=Math.max(8,Math.min(innerHeight-h-8,r.bottom+6))+'px';
  #| };
  #| const close=(restore=false)=>{const p=panel();if(!p||!open())return;if(restore)trigger()?.focus({preventScroll:true});if(native)p.hidePopover();else p.removeAttribute('data-open');trigger()?.setAttribute('aria-expanded','false');if(restore)trigger()?.focus({preventScroll:true});};
  #| const show=(keyboard=false)=>{const p=panel();if(!p)return;enter=keyboard;if(native){p.showPopover({source:trigger()});if(keyboard){(keyboard==='last'?items().at(-1):items()[0])?.focus({preventScroll:true});enter=false;}}else{p.setAttribute('data-open','');trigger()?.setAttribute('aria-expanded','true');position();if(keyboard)(keyboard==='last'?items().at(-1):items()[0])?.focus();enter=false;}};
  #| on(document,'toggle',e=>{if(e.target!==panel())return;const isOpen=e.newState==='open';trigger()?.setAttribute('aria-expanded',String(isOpen));if(isOpen){position();if(enter)(enter==='last'?items().at(-1):items()[0])?.focus({preventScroll:true});enter=false;}},{capture:true});
  #| on(document,'click',e=>{
  #|  const target=e.target instanceof Element?e.target:null;if(!target)return;
  #|  if(suppressClick){suppressClick=false;e.preventDefault();e.stopImmediatePropagation();return;}
  #|  if(target.closest('#space-switcher')){enter=e.detail===0;if(!native||!('commandForElement' in HTMLButtonElement.prototype)){e.preventDefault();open()?close(true):show(enter);}return;}
  #|  if(target.closest('#space-switcher-panel a,#space-switcher-panel .space-menu-footer button'))close(false);
  #|  else if(!native&&open()&&!target.closest('#space-switcher-panel'))close(false);
  #| },{capture:true});
  #| on(document,'focusin',e=>{if(open()&&!panel()?.contains(e.target)&&!trigger()?.contains(e.target))close(false);});
  #| const remember=()=>new Map(rows().map(row=>[row.dataset.spaceId,row.getBoundingClientRect()]));
  #| const requestMove=(row,before)=>{pending={rects:remember(),id:row.dataset.spaceId,focus:document.activeElement?.classList.contains('space-reorder-grip')};move(row.dataset.spaceId,before);};
  #| on(document,'ourdocs:space-order-rendered',e=>{
  #|  if(!pending||pending.id!==e.detail)return;const state=pending;pending=null;
  #|  const list=rows(),row=list.find(row=>row.dataset.spaceId===state.id);
  #|  row?.scrollIntoView({block:'nearest',inline:'nearest'});if(state.focus)row?.querySelector('.space-reorder-grip')?.focus({preventScroll:true});
  #|  if(matchMedia('(prefers-reduced-motion:reduce)').matches)return;
  #|  for(const item of list){const old=state.rects.get(item.dataset.spaceId),now=item.getBoundingClientRect();if(old&&Math.abs(old.top-now.top)>.5)item.animate({translate:[`0 ${old.top-now.top}px`,'0 0']},{duration:150,easing:'cubic-bezier(.2,.7,.2,1)'});}
  #| });
  #| const destination=()=>{
  #|  if(!drag)return;const list=drag.list,rect=list.getBoundingClientRect(),y=Math.max(rect.top,Math.min(rect.bottom,drag.y))-rect.top+list.scrollTop;
  #|  const other=rows().filter(row=>row!==drag.row);const next=other.find(row=>row.offsetTop+row.offsetHeight/2>y);
  #|  drag.before=next?.dataset.spaceId||'';
  #|  const original=drag.row.nextElementSibling?.dataset.spaceId||'';
  #|  if(drag.before===original){list.removeAttribute('data-drop');return;}
  #|  const line=next?next.offsetTop:other.length?other.at(-1).offsetTop+other.at(-1).offsetHeight:0;
  #|  list.style.setProperty('--space-drop-y',line+'px');list.setAttribute('data-drop','');
  #| };
  #| const tick=time=>{
  #|  if(!drag?.active)return;const r=drag.list.getBoundingClientRect(),zone=Math.min(40,r.height/3),elapsed=Math.min(32,time-(drag.time||time));drag.time=time;
  #|  const speed=drag.y<r.top+zone?-Math.min(1,(r.top+zone-drag.y)/zone):drag.y>r.bottom-zone?Math.min(1,(drag.y-r.bottom+zone)/zone):0;
  #|  drag.list.scrollTop+=speed*elapsed*.5;
  #|  drag.row.style.translate=`0 ${drag.y-drag.startY+drag.list.scrollTop-drag.scroll}px`;destination();frame=requestAnimationFrame(tick);
  #| };
  #| const finish=(cancel=false)=>{
  #|  if(!drag)return;const state=drag;cancelAnimationFrame(frame);frame=0;
  #|  if(state.active&&!cancel){pending={rects:remember(),id:state.row.dataset.spaceId,focus:true};}
  #|  drag=null;state.row.style.removeProperty('translate');state.row.removeAttribute('data-dragging');state.list.removeAttribute('data-drop');state.list.style.removeProperty('--space-drop-y');document.documentElement.removeAttribute('data-space-dragging');
  #|  if(state.handle.hasPointerCapture(state.pointer))state.handle.releasePointerCapture(state.pointer);
  #|  if(state.active){suppressClick=true;setTimeout(()=>{suppressClick=false;},0);}
  #|  if(state.active&&!cancel&&(state.row.nextElementSibling?.dataset.spaceId||'')!==state.before)move(state.row.dataset.spaceId,state.before);
  #|  else{pending=null;state.handle.focus({preventScroll:true});}
  #| };
  #| on(document,'pointerdown',e=>{
  #|  const handle=e.target instanceof Element?e.target.closest('#space-options .space-reorder-grip'):null;
  #|  if(!handle||handle.disabled||handle.getAttribute('aria-disabled')==='true'||e.button!==0||drag)return;const row=handle.closest('.space-option-row'),list=row.parentElement;
  #|  e.preventDefault();handle.focus({preventScroll:true});handle.setPointerCapture(e.pointerId);
  #|  drag={handle,row,list,pointer:e.pointerId,startY:e.clientY,y:e.clientY,scroll:list.scrollTop,active:false,before:row.nextElementSibling?.dataset.spaceId||''};
  #| });
  #| on(document,'pointermove',e=>{
  #|  if(!drag||e.pointerId!==drag.pointer)return;drag.y=e.clientY;
  #|  if(!drag.active&&Math.abs(e.clientY-drag.startY)>4){drag.active=true;drag.row.setAttribute('data-dragging','');document.documentElement.setAttribute('data-space-dragging','');frame=requestAnimationFrame(tick);}
  #|  if(drag.active){e.preventDefault();destination();}
  #| },{passive:false});
  #| on(document,'pointerup',e=>{if(drag&&e.pointerId===drag.pointer){drag.y=e.clientY;if(drag.active)destination();finish(false);}});
  #| on(document,'pointercancel',e=>{if(drag&&e.pointerId===drag.pointer)finish(true);});
  #| on(document,'lostpointercapture',e=>{if(drag&&e.pointerId===drag.pointer)finish(true);});
  #| on(document,'keydown',e=>{
  #|  if(drag&&e.key==='Escape'){e.preventDefault();e.stopImmediatePropagation();finish(true);return;}
  #|  if(e.key==='Escape'&&open()){e.preventDefault();e.stopImmediatePropagation();close(true);return;}
  #|  const target=e.target instanceof Element?e.target:null;if(!target)return;
  #|  if(target.closest('#space-switcher')&&['ArrowDown','ArrowUp'].includes(e.key)){e.preventDefault();show(e.key==='ArrowUp'?'last':true);if(open()){if(e.key==='ArrowUp')items().at(-1)?.focus();else items()[0]?.focus();}return;}
  #|  if(!open()||!panel()?.contains(target))return;
  #|  const handle=target.closest('.space-reorder-grip');
  #|  if(handle&&['ArrowUp','ArrowDown'].includes(e.key)){
  #|   e.preventDefault();if(handle.disabled||handle.getAttribute('aria-disabled')==='true')return;const list=rows(),row=handle.closest('.space-option-row'),index=list.indexOf(row),next=index+(e.key==='ArrowUp'?-1:1);
  #|   if(next<0||next>=list.length)return;requestMove(row,e.key==='ArrowUp'?list[next].dataset.spaceId:list[next+1]?.dataset.spaceId||'');return;
  #|  }
  #|  if(e.key==='Escape'){e.preventDefault();e.stopImmediatePropagation();close(true);return;}
  #|  if(['ArrowDown','ArrowUp','Home','End'].includes(e.key)){
  #|   e.preventDefault();const list=items(),index=list.indexOf(document.activeElement);const next=e.key==='Home'?0:e.key==='End'?list.length-1:(index+(e.key==='ArrowUp'?-1:1)+list.length)%list.length;list[next]?.focus();
  #|  }
  #| },{capture:true});
  #| on(document,'ourdocs:spaces-changed',()=>move('',''));
  #| on(window,'resize',position);on(window,'scroll',position,{capture:true,passive:true});
  #| return()=>{finish(true);close(false);controller.abort();};
  #| }
