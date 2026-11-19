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
  #| const grip='[data-sort-handle]',link='[data-sort-link]',control=target=>target instanceof Element?target.closest(selector+' :is('+grip+','+link+')'):null;
  #| const ready=list=>list?.matches(selector)&&list.getAttribute('aria-busy')!=='true';
  #| const scroller=list=>{let p=list;while(p&&p!==document.body){if(/auto|scroll/.test(getComputedStyle(p).overflowY)&&p.scrollHeight>p.clientHeight)return p;p=p.parentElement;}return document.scrollingElement;};
  #| const rect=el=>el===document.scrollingElement?{top:0,bottom:innerHeight,height:innerHeight}:el.getBoundingClientRect();
  #| let drag=null,frame=0,pending=null,suppress=false;
  #| const remember=list=>new Map(rows(list).map(row=>[id(row),row.getBoundingClientRect()]));
  #| const rememberMove=(row,focus)=>({list:row.parentElement,id:id(row),rects:remember(row.parentElement),focus});
  #| const step=(source,direction,focus)=>{
  #|  const row=source.closest('[data-sort-id]'),list=row?.parentElement;if(!ready(list))return;
  #|  const items=rows(list),next=items.indexOf(row)+direction;if(next<0||next>=items.length)return;
  #|  pending=rememberMove(row,focus);reorder(id(row),direction<0?id(items[next]):id(items[next+1]));
  #| };
  #| on('ourdocs:sorted',event=>{
  #|  if(!pending||event.detail.scope!==scope||event.detail.id!==pending.id)return;const state=pending;pending=null;
  #|  const list=rows(state.list),row=list.find(row=>id(row)===state.id);row?.scrollIntoView({block:'nearest',inline:'nearest'});row?.querySelector(state.focus)?.focus({preventScroll:true});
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
  #| const finish=(cancel=false,suppressClick=false)=>{if(!drag)return;const state=drag;cancelAnimationFrame(frame);frame=0;
  #|  const moved=state.active&&!cancel&&state.row.parentElement===state.list&&ready(state.list)&&id(state.row.nextElementSibling)!==state.before;
  #|  if(moved)pending=rememberMove(state.row,state.fromLink?link:grip);drag=null;
  #|  state.row.style.removeProperty('translate');state.row.removeAttribute('data-dragging');state.list.removeAttribute('data-drop');state.list.style.removeProperty('--sort-drop-y');document.documentElement.removeAttribute('data-list-dragging');
  #|  if(state.handle.hasPointerCapture(state.pointer))state.handle.releasePointerCapture(state.pointer);
  #|  if(state.active&&suppressClick)suppress=true;
  #|  if(moved)reorder(id(state.row),state.before);else if(state.active||!state.fromLink)state.handle.focus({preventScroll:true});
  #| };
  #| on('click',event=>{
  #|  if(suppress&&event.detail>0){suppress=false;event.preventDefault();event.stopImmediatePropagation();return;}
  #|  const button=event.target instanceof Element?event.target.closest(selector+' [data-sort-step]'):null;
  #|  if(button&&!button.disabled)step(button,button.dataset.sortStep==='up'?-1:1,'.document-more');
  #| },{capture:true});
  #| on('pointerdown',event=>{
  #|  if(drag||!event.isPrimary)return;suppress=false;
  #|  const handle=control(event.target);if(!handle||handle.disabled||handle.getAttribute('aria-disabled')==='true'||event.button!==0)return;
  #|  const fromLink=handle.matches(link);
  #|  if(fromLink&&(event.pointerType==='touch'||event.metaKey||event.ctrlKey||event.altKey||event.shiftKey))return;
  #|  const row=handle.closest('[data-sort-id]'),list=row?.parentElement;if(!ready(list))return;
  #|  // Leave navigation and touch scrolling native until a row drag is committed.
  #|  if(!fromLink){event.preventDefault();handle.focus({preventScroll:true});handle.setPointerCapture(event.pointerId);}
  #|  const port=scroller(list);drag={handle,row,list,fromLink,scrollport:port,pointer:event.pointerId,startY:event.clientY,y:event.clientY,scroll:port.scrollTop,active:false,before:id(row.nextElementSibling)};
  #| });
  #| on('pointermove',event=>{
  #|  if(!drag||event.pointerId!==drag.pointer)return;drag.y=event.clientY;
  #|  if(!drag.active&&Math.abs(drag.y-drag.startY)>4){
  #|   if(!drag.handle.isConnected||!ready(drag.list)){finish(true);return;}
  #|   if(drag.fromLink){drag.handle.setPointerCapture(drag.pointer);drag.handle.focus({preventScroll:true});}
  #|   drag.active=true;drag.row.setAttribute('data-dragging','');document.documentElement.setAttribute('data-list-dragging','');frame=requestAnimationFrame(tick);
  #|  }
  #|  if(drag.active){event.preventDefault();destination();}
  #| },{passive:false});
  #| on('pointerup',event=>{if(drag&&event.pointerId===drag.pointer){drag.y=event.clientY;if(drag.active)destination();finish(false,true);}if(suppress)setTimeout(()=>suppress=false,0);});
  #| on('pointercancel',event=>{if(drag&&event.pointerId===drag.pointer)finish(true);});on('lostpointercapture',event=>{if(drag&&event.pointerId===drag.pointer)finish(true);});
  #| window.addEventListener('blur',()=>finish(true),{signal});
  #| on('keydown',event=>{if(drag&&event.key==='Escape'){event.preventDefault();event.stopImmediatePropagation();finish(true,true);return;}
  #|  const handle=control(event.target);if(!handle||!['ArrowUp','ArrowDown'].includes(event.key))return;
  #|  const fromLink=handle.matches(link);
  #|  if(fromLink&&(!event.altKey||!event.shiftKey||event.ctrlKey||event.metaKey))return;
  #|  event.preventDefault();event.stopImmediatePropagation();if(handle.disabled||handle.getAttribute('aria-disabled')==='true')return;
  #|  step(handle,event.key==='ArrowUp'?-1:1,fromLink?link:grip);
  #| },{capture:true});
  #| return()=>{finish(true);controller.abort();};
  #| }

///|
extern "js" fn settle_sortable(scope : String, id : String) -> Unit =
  #|(scope,id)=>document.dispatchEvent(new CustomEvent('ourdocs:sorted',{detail:{scope,id}}))
