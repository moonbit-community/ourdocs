///|
/// Pointer-only interop: geometry/preview are browser-owned; a successful drop
/// reports stable leaf IDs to the MoonBit command controller.
extern "js" fn attach_drag(
  id : String,
  feedback : (String, String, String) -> DragFeedback,
  callback : (String) -> Unit,
) -> DragBridge =
  #|(id,feedback,callback)=>{
  #| const abort=new AbortController(),options={signal:abort.signal};
  #| let drag=null,frame=0;
  #| const surface=()=>document.getElementById(id);
  #| const state=()=>document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.state;
  #| const emit=(kind,block='',target='',after=false,placement='')=>callback(JSON.stringify({kind,block,target,after,placement,left:0,top:0,right:0,bottom:0}));
  #| const clean=()=>{cancelAnimationFrame(frame);frame=0;drag?.feedback?.dispose();drag?.line?.remove();surface()?.querySelectorAll('[data-drag-source]').forEach(el=>el.removeAttribute('data-drag-source'));if(drag?.active)document.documentElement.classList.remove('editor-is-dragging');drag=null;};
  #| const nodeId=el=>el.dataset.blockId||el.dataset.quoteId||el.dataset.tableId;
  #| const find=block=>[...(surface()?.querySelectorAll('[data-block-id],[data-quote-id],[data-table-id]')||[])].find(el=>nodeId(el)===block);
  #| const item=block=>block?.parentElement?.matches('li')?block.parentElement:block;
  #| const valid=()=>{const current=state();return current&&!current.readOnly&&!current.composing&&find(drag.source);};
  #| const paint=()=>{
  #|   frame=0;if(!drag?.active)return;if(!valid()){clean();emit('dragcancel');return;}
  #|   const owner=surface().getBoundingClientRect();
  #|   if(drag.y<48)window.scrollBy(0,-12);else if(drag.y>innerHeight-48)window.scrollBy(0,12);
  #|   drag.feedback.move(drag.x,drag.y);
  #|   const source=find(drag.source),sourceRow=item(source),sourceIsList=sourceRow!==source;
  #|   const candidates=[...surface().querySelectorAll('[data-block-id]')].filter(el=>!sourceRow.contains(el));
  #|   let target=null,best=Infinity;
  #|   const hit=document.elementFromPoint(drag.x,drag.y)?.closest('.blocks-surface');
  #|   if((!hit||hit.id===id)&&drag.x>=owner.left-72&&drag.x<=owner.right+32){for(const element of candidates){const r=element.getBoundingClientRect(),clip=element.closest('.blocks-table-scroller')?.getBoundingClientRect();if(clip&&(drag.x<clip.left||drag.x>clip.right||r.right<clip.left||r.left>clip.right))continue;const horizontal=Math.max(r.left-drag.x,0,drag.x-r.right),distance=Math.hypot(horizontal,drag.y-(r.top+r.bottom)/2);if(distance<best){best=distance;target=element;}}}
  #|   // A container boundary is a real destination even if its only child is
  #|   // the source. The left gutter selects the outer scope of nested content.
  #|   let boundary=null;
  #|   if((!hit||hit.id===id)&&drag.x>=owner.left-72&&drag.x<=owner.right+32){
  #|     for(const container of surface().querySelectorAll('[data-block-container]')){
  #|       if(sourceRow.contains(container))continue;
  #|       const r=container.getBoundingClientRect(),top=Math.abs(drag.y-r.top),bottom=Math.abs(drag.y-r.bottom),distance=Math.min(top,bottom);
  #|       // Above or below a container, its edge is closer than a descendant's
  #|       // center. This outer-scope destination needs no following text block.
  #|       const outside=(drag.y<r.top||drag.y>r.bottom)&&drag.x>=r.left-24&&drag.x<=r.right+24;
  #|       if((!target||outside||drag.x<=r.left+12)&&(distance<best)&&(!target||outside||distance<=24)){target=container;boundary=bottom<top;best=distance;}
  #|     }
  #|   }
  #|   if(target){
  #|     const r=target.getBoundingClientRect(),row=item(target),after=boundary??(drag.y>(r.top+r.bottom)/2);
  #|     const nest=boundary===null&&after&&target.hasAttribute('data-list-depth')&&Number(target.dataset.listDepth)<8&&drag.x>=r.left+110&&!source.matches('[data-block-atomic],.blocks-code-block,[data-block-container]');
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
  #|     const plan={target:nodeId(target),element:target,parent:target.parentElement,after,placement:nest?'inside-list':'',scope:target.hasAttribute('data-block-container')?'container':'block',left,top:nest?r.bottom:after?row.getBoundingClientRect().bottom:r.top,width:r.right-left,markerOffset,list:sourceIsList||nest};
  #|     // The displayed destination is the command plan. Releasing the pointer
  #|     // commits this plan rather than hit-testing another structural scope.
  #|     drag.plan=plan;drag.line.hidden=false;
  #|     drag.line.style.left=`${plan.left}px`;drag.line.style.top=`${plan.top}px`;drag.line.style.width=`${plan.width}px`;
  #|     drag.line.toggleAttribute('data-list-item',plan.list);
  #|     if(plan.list)drag.line.style.setProperty('--editor-drop-marker-offset',`${plan.markerOffset}px`);
  #|     drag.line.dataset.dropTarget=plan.target;drag.line.dataset.dropAfter=String(plan.after);
  #|     drag.line.dataset.dropScope=plan.scope;
  #|     drag.line.dataset.dropPlacement=plan.placement;
  #|   }
  #|   else{drag.plan=null;drag.line.hidden=true;}
  #|   frame=requestAnimationFrame(paint);
  #| };
  #| document.addEventListener('pointerdown',event=>{
  #|   const handle=event.target.closest?.('[data-drag-handle],[data-block-drag]'),owner=handle?.dataset.editorOwner||handle?.closest('[data-editor-chrome]')?.dataset.editorChrome;
  #|   if(event.button!==0||owner!==id||state()?.readOnly||state()?.composing)return;
  #|   const source=handle.dataset.blockDrag||handle.closest('[data-block-rail]')?.dataset.blockRail;if(!source||!find(source))return;
  #|   clean();
  #|   drag={source,pointer:event.pointerId,startX:event.clientX,startY:event.clientY,x:event.clientX,y:event.clientY,active:false,plan:null};
  #| },{...options,capture:true});
  #| document.addEventListener('pointermove',event=>{
  #|   if(!drag||event.pointerId!==drag.pointer)return;drag.x=event.clientX;drag.y=event.clientY;
  #|   if(!drag.active&&Math.hypot(drag.x-drag.startX,drag.y-drag.startY)>6){
  #|     if(!valid()){clean();return;}drag.active=true;
  #|     drag.feedback=feedback(id,drag.source,'block');
  #|     drag.line=document.createElement('div');drag.line.className='editor-drop-indicator';drag.line.setAttribute('aria-hidden','true');document.body.append(drag.line);emit('dragstart',drag.source);frame=requestAnimationFrame(paint);
  #|   }
  #|   if(drag.active)event.preventDefault();
  #| },{...options,capture:true});
  #| document.addEventListener('pointerup',event=>{
  #|   if(!drag||event.pointerId!==drag.pointer)return;
  #|   if(!drag.active){clean();return;}
  #|   event.preventDefault();event.stopImmediatePropagation();
  #|   const {source,plan}=drag,allowed=valid()&&plan&&!drag.line.hidden&&find(plan.target)===plan.element&&plan.element.parentElement===plan.parent;clean();
  #|   // Suppress the synthetic click after a completed drag, but preserve the
  #|   // handle's ordinary click-to-menu behavior below the drag threshold.
  #|   const blockClick=event=>{event.preventDefault();event.stopImmediatePropagation();};document.addEventListener('click',blockClick,{capture:true,once:true,signal:abort.signal});setTimeout(()=>document.removeEventListener('click',blockClick,true),0);
  #|   if(allowed){emit('drop',source,plan.target,plan.after,plan.placement);document.dispatchEvent(new CustomEvent('ourdocs-block-drop',{detail:{owner:id,source,target:plan.target,after:plan.after,placement:plan.placement,scope:plan.scope}}));}else emit('dragcancel');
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
