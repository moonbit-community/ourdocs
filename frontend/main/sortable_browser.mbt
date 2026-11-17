///|
/// Shared pointer and keyboard adapter for space and document lists. The caller
/// owns ordered data and persistence; this adapter never rewrites that data.
extern "js" fn listen_sortable_list(
  scope : String,
  reorder : (String, String) -> Unit,
) -> () -> Unit =
  #|(scope,reorder)=>{
  #| const controller=new AbortController(),signal=controller.signal,on=(type,fn,opts={})=>document.addEventListener(type,fn,{...opts,signal});
  #| const selector=`[data-sort-scope="${scope}"]`,rows=list=>[...list.children].filter(el=>el.hasAttribute('data-sort-id')),id=row=>row?.dataset.sortId||'';
  #| const scroller=list=>{let p=list;while(p&&p!==document.body){if(/auto|scroll/.test(getComputedStyle(p).overflowY)&&p.scrollHeight>p.clientHeight)return p;p=p.parentElement;}return document.scrollingElement;};
  #| const rect=el=>el===document.scrollingElement?{top:0,bottom:innerHeight,height:innerHeight}:el.getBoundingClientRect();
  #| let drag=null,frame=0,pending=null,suppress=false;
  #| const remember=list=>new Map(rows(list).map(row=>[id(row),row.getBoundingClientRect()]));
  #| const submit=(row,before)=>{pending={list:row.parentElement,id:id(row),rects:remember(row.parentElement),focus:document.activeElement?.matches('[data-sort-handle]')};reorder(id(row),before);};
  #| on('ourdocs:sorted',event=>{
  #|  if(!pending||event.detail.scope!==scope||event.detail.id!==pending.id)return;const state=pending;pending=null;
  #|  const list=rows(state.list),row=list.find(row=>id(row)===state.id);row?.scrollIntoView({block:'nearest',inline:'nearest'});if(state.focus)row?.querySelector('[data-sort-handle]')?.focus({preventScroll:true});
  #|  if(matchMedia('(prefers-reduced-motion:reduce)').matches)return;
  #|  for(const item of list){const old=state.rects.get(id(item)),now=item.getBoundingClientRect();if(old&&Math.abs(old.top-now.top)>.5)item.animate({translate:[`0 ${old.top-now.top}px`,'0 0']},{duration:150,easing:'cubic-bezier(.2,.7,.2,1)'});}
  #| });
  #| const destination=()=>{
  #|  if(!drag)return;const list=drag.list,port=rect(drag.scrollport),y=Math.max(port.top,Math.min(port.bottom,drag.y)),others=rows(list).filter(row=>row!==drag.row);
  #|  const next=others.find(row=>{const r=row.getBoundingClientRect();return r.top+r.height/2>y;});drag.before=id(next);
  #|  if(drag.before===id(drag.row.nextElementSibling)){list.removeAttribute('data-drop');return;}
  #|  const line=next?next.getBoundingClientRect().top:others.at(-1)?.getBoundingClientRect().bottom||list.getBoundingClientRect().top;
  #|  list.style.setProperty('--sort-drop-y',line-list.getBoundingClientRect().top+list.scrollTop+'px');list.setAttribute('data-drop','');
  #| };
  #| const tick=time=>{if(!drag?.active)return;const r=rect(drag.scrollport),zone=Math.min(40,r.height/3),elapsed=Math.min(32,time-(drag.time||time));drag.time=time;
  #|  const speed=drag.y<r.top+zone?-Math.min(1,(r.top+zone-drag.y)/zone):drag.y>r.bottom-zone?Math.min(1,(drag.y-r.bottom+zone)/zone):0;drag.scrollport.scrollTop+=speed*elapsed*.5;
  #|  drag.row.style.translate=`0 ${drag.y-drag.startY+drag.scrollport.scrollTop-drag.scroll}px`;destination();frame=requestAnimationFrame(tick);};
  #| const finish=(cancel=false)=>{if(!drag)return;const state=drag;cancelAnimationFrame(frame);frame=0;
  #|  if(state.active&&!cancel)pending={list:state.list,id:id(state.row),rects:remember(state.list),focus:true};drag=null;
  #|  state.row.style.removeProperty('translate');state.row.removeAttribute('data-dragging');state.list.removeAttribute('data-drop');state.list.style.removeProperty('--sort-drop-y');document.documentElement.removeAttribute('data-list-dragging');
  #|  if(state.handle.hasPointerCapture(state.pointer))state.handle.releasePointerCapture(state.pointer);if(state.active){suppress=true;setTimeout(()=>suppress=false,0);}
  #|  if(state.active&&!cancel&&id(state.row.nextElementSibling)!==state.before)reorder(id(state.row),state.before);else{pending=null;state.handle.focus({preventScroll:true});}
  #| };
  #| on('click',event=>{if(suppress){suppress=false;event.preventDefault();event.stopImmediatePropagation();}},{capture:true});
  #| on('pointerdown',event=>{const handle=event.target instanceof Element?event.target.closest(selector+' [data-sort-handle]'):null;
  #|  if(!handle||handle.disabled||handle.getAttribute('aria-disabled')==='true'||event.button!==0||drag)return;const row=handle.closest('[data-sort-id]'),list=row?.parentElement;if(!row||!list?.matches(selector))return;
  #|  event.preventDefault();handle.focus({preventScroll:true});handle.setPointerCapture(event.pointerId);const port=scroller(list);drag={handle,row,list,scrollport:port,pointer:event.pointerId,startY:event.clientY,y:event.clientY,scroll:port.scrollTop,active:false,before:id(row.nextElementSibling)};
  #| });
  #| on('pointermove',event=>{if(!drag||event.pointerId!==drag.pointer)return;drag.y=event.clientY;if(!drag.active&&Math.abs(drag.y-drag.startY)>4){drag.active=true;drag.row.setAttribute('data-dragging','');document.documentElement.setAttribute('data-list-dragging','');frame=requestAnimationFrame(tick);}if(drag.active){event.preventDefault();destination();}},{passive:false});
  #| on('pointerup',event=>{if(drag&&event.pointerId===drag.pointer){drag.y=event.clientY;if(drag.active)destination();finish(false);}});
  #| on('pointercancel',event=>{if(drag&&event.pointerId===drag.pointer)finish(true);});on('lostpointercapture',event=>{if(drag&&event.pointerId===drag.pointer)finish(true);});
  #| on('keydown',event=>{if(drag&&event.key==='Escape'){event.preventDefault();event.stopImmediatePropagation();finish(true);return;}
  #|  const handle=event.target instanceof Element?event.target.closest(selector+' [data-sort-handle]'):null;if(!handle||!['ArrowUp','ArrowDown'].includes(event.key))return;event.preventDefault();event.stopImmediatePropagation();if(handle.disabled||handle.getAttribute('aria-disabled')==='true')return;
  #|  const row=handle.closest('[data-sort-id]'),list=rows(row.parentElement),at=list.indexOf(row),next=at+(event.key==='ArrowUp'?-1:1);if(next<0||next>=list.length)return;submit(row,event.key==='ArrowUp'?id(list[next]):id(list[next+1]));
  #| },{capture:true});
  #| return()=>{finish(true);controller.abort();};
  #| }

///|
extern "js" fn settle_sortable(scope : String, id : String) -> Unit =
  #|(scope,id)=>document.dispatchEvent(new CustomEvent('ourdocs:sorted',{detail:{scope,id}}))
