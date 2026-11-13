///|
/// Pointer-only interop: geometry/preview are browser-owned; a successful drop
/// reports stable leaf IDs to the MoonBit command controller.
extern "js" fn attach_drag(
  id : String,
  callback : (String) -> Unit,
) -> DragBridge =
  #|(id,callback)=>{
  #| const abort=new AbortController(),options={signal:abort.signal};
  #| let drag=null,frame=0;
  #| const surface=()=>document.getElementById(id);
  #| const state=()=>document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.state;
  #| const emit=(kind,block='',target='',after=false,placement='')=>callback(JSON.stringify({kind,block,target,after,placement,left:0,top:0,right:0,bottom:0}));
  #| const clean=()=>{cancelAnimationFrame(frame);frame=0;drag?.ghost?.remove();drag?.line?.remove();surface()?.querySelectorAll('[data-drag-source]').forEach(el=>el.removeAttribute('data-drag-source'));if(drag?.active)document.documentElement.classList.remove('editor-is-dragging');drag=null;};
  #| const nodeId=el=>el.dataset.blockId||el.dataset.quoteId;
  #| const find=block=>[...(surface()?.querySelectorAll('[data-block-id],[data-quote-id]')||[])].find(el=>nodeId(el)===block);
  #| const item=block=>block?.parentElement?.matches('li')?block.parentElement:block;
  #| const valid=()=>{const current=state();return current&&!current.readOnly&&!current.composing&&find(drag.source);};
  #| const paint=()=>{
  #|   frame=0;if(!drag?.active)return;if(!valid()){clean();emit('dragcancel');return;}
  #|   const owner=surface().getBoundingClientRect();
  #|   if(drag.y<48)window.scrollBy(0,-12);else if(drag.y>innerHeight-48)window.scrollBy(0,12);
  #|   drag.ghost.style.left=`${Math.max(8,Math.min(drag.x+14,innerWidth-drag.ghost.offsetWidth-8))}px`;drag.ghost.style.top=`${Math.max(8,drag.y+12)}px`;
  #|   const source=find(drag.source),sourceRow=item(source),sourceIsList=sourceRow!==source;
  #|   const candidates=[...surface().querySelectorAll('[data-block-id]')].filter(el=>!sourceRow.contains(el));
  #|   let target=null,best=Infinity;
  #|   const hit=document.elementFromPoint(drag.x,drag.y)?.closest('.blocks-surface');
  #|   if((!hit||hit.id===id)&&drag.x>=owner.left-72&&drag.x<=owner.right+32){for(const element of candidates){const r=element.getBoundingClientRect(),distance=Math.abs(drag.y-(r.top+r.bottom)/2);if(distance<best){best=distance;target=element;}}}
  #|   // A container boundary is a real destination even if its only child is
  #|   // the source. The left gutter selects the outer scope of nested content.
  #|   let boundary=null;
  #|   if((!hit||hit.id===id)&&drag.x>=owner.left-72&&drag.x<=owner.right+32){
  #|     for(const quote of surface().querySelectorAll('[data-quote-id]')){
  #|       if(sourceRow.contains(quote))continue;
  #|       const r=quote.getBoundingClientRect(),top=Math.abs(drag.y-r.top),bottom=Math.abs(drag.y-r.bottom),distance=Math.min(top,bottom);
  #|       if((!target||drag.x<=r.left+12)&&(distance<best)&&(!target||distance<=24)){target=quote;boundary=bottom<top;best=distance;}
  #|     }
  #|   }
  #|   if(target){
  #|     const r=target.getBoundingClientRect(),row=item(target),after=boundary??(drag.y>(r.top+r.bottom)/2);
  #|     const nest=boundary===null&&after&&target.hasAttribute('data-list-depth')&&Number(target.dataset.listDepth)<8&&drag.x>=r.left+110&&!source.matches('[data-block-atomic],.blocks-code-block,[data-quote-id]');
  #|     let left=r.left,markerOffset=0;
  #|     // Moving preserves the source type; preview its layout at the destination.
  #|     if(sourceIsList){
  #|       markerOffset=row!==target?r.left-row.parentElement.getBoundingClientRect().left:source.getBoundingClientRect().left-sourceRow.parentElement.getBoundingClientRect().left;
  #|       if(row===target)left+=markerOffset;
  #|     }else if(row!==target){
  #|       let list=row.parentElement;while(list.parentElement.matches('li'))list=list.parentElement.parentElement;
  #|       left=list.getBoundingClientRect().left;
  #|     }
  #|     if(nest){left=r.left+26;markerOffset=26;}
  #|     drag.target=nodeId(target);drag.after=after;drag.line.hidden=false;
  #|     drag.placement=nest?'inside-list':'';
  #|     drag.line.style.left=`${left}px`;drag.line.style.top=`${nest?r.bottom:after?row.getBoundingClientRect().bottom:r.top}px`;drag.line.style.width=`${r.right-left}px`;
  #|     drag.line.toggleAttribute('data-list-item',sourceIsList||nest);
  #|     if(sourceIsList||nest)drag.line.style.setProperty('--editor-drop-marker-offset',`${markerOffset}px`);
  #|     drag.line.dataset.dropTarget=drag.target;drag.line.dataset.dropAfter=String(after);
  #|     drag.line.dataset.dropScope=target.hasAttribute('data-quote-id')?'container':'block';
  #|     drag.line.dataset.dropPlacement=drag.placement;
  #|   }
  #|   else{drag.target='';drag.line.hidden=true;}
  #|   frame=requestAnimationFrame(paint);
  #| };
  #| document.addEventListener('pointerdown',event=>{
  #|   const handle=event.target.closest?.('[data-drag-handle]'),chrome=handle?.closest('[data-editor-chrome]');
  #|   if(event.button!==0||chrome?.dataset.editorChrome!==id||state()?.readOnly||state()?.composing)return;
  #|   const source=handle.closest('[data-block-rail]')?.dataset.blockRail;if(!source||!find(source))return;
  #|   clean();
  #|   drag={source,pointer:event.pointerId,startX:event.clientX,startY:event.clientY,x:event.clientX,y:event.clientY,active:false,target:'',after:false};
  #| },{...options,capture:true});
  #| document.addEventListener('pointermove',event=>{
  #|   if(!drag||event.pointerId!==drag.pointer)return;drag.x=event.clientX;drag.y=event.clientY;
  #|   if(!drag.active&&Math.hypot(drag.x-drag.startX,drag.y-drag.startY)>6){
  #|     if(!valid()){clean();return;}drag.active=true;
  #|     const block=find(drag.source);item(block).dataset.dragSource='true';
  #|     drag.ghost=document.createElement('div');drag.ghost.className='editor-drag-preview';drag.ghost.setAttribute('aria-hidden','true');drag.ghost.textContent=item(block).innerText;drag.ghost.style.width=`${Math.min(360,block.getBoundingClientRect().width)}px`;
  #|     if(block.matches('[data-block-atomic=divider]')){drag.ghost.textContent='';drag.ghost.append(document.createElement('hr'));}
  #|     else if(block.matches('[data-block-atomic=image]')){const img=block.querySelector('img');if(img){const preview=img.cloneNode();preview.removeAttribute('loading');preview.style.cssText='display:block;max-width:100%;max-height:120px;object-fit:contain';drag.ghost.textContent='';drag.ghost.append(preview);}}
  #|     drag.line=document.createElement('div');drag.line.className='editor-drop-indicator';drag.line.setAttribute('aria-hidden','true');document.body.append(drag.ghost,drag.line);document.documentElement.classList.add('editor-is-dragging');emit('dragstart',drag.source);frame=requestAnimationFrame(paint);
  #|   }
  #|   if(drag.active)event.preventDefault();
  #| },{...options,capture:true});
  #| document.addEventListener('pointerup',event=>{
  #|   if(!drag||event.pointerId!==drag.pointer)return;
  #|   if(!drag.active){clean();return;}
  #|   event.preventDefault();event.stopImmediatePropagation();
  #|   drag.x=event.clientX;drag.y=event.clientY;cancelAnimationFrame(frame);paint();if(!drag)return;
  #|   const {source,target,after,placement}=drag,allowed=valid()&&!!find(target);clean();
  #|   // Suppress the synthetic click after a completed drag, but preserve the
  #|   // handle's ordinary click-to-menu behavior below the drag threshold.
  #|   const blockClick=event=>{event.preventDefault();event.stopImmediatePropagation();};document.addEventListener('click',blockClick,{capture:true,once:true,signal:abort.signal});setTimeout(()=>document.removeEventListener('click',blockClick,true),0);
  #|   if(allowed)emit('drop',source,target,after,placement);else emit('dragcancel');
  #| },{...options,capture:true});
  #| document.addEventListener('pointercancel',()=>{if(drag?.active){clean();emit('dragcancel');}else clean();},options);
  #| window.addEventListener('blur',()=>{if(drag?.active){clean();emit('dragcancel');}else clean();},options);
  #| document.addEventListener('keydown',event=>{if(drag?.active&&event.key==='Escape'){event.preventDefault();event.stopImmediatePropagation();clean();emit('dragcancel');}},{...options,capture:true});
  #| return {dispose:()=>{abort.abort();clean();}};
  #|}

///|
#external
priv type DragBridge

///|
extern "js" fn detach_drag(bridge : DragBridge) -> Unit =
  #|(bridge)=>bridge.dispose()
