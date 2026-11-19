///|
fn block_drop_destination(
  target : String,
  after : Bool,
  placement : String,
) -> @core.BlockDestination {
  if placement == "inside-list" {
    InsideList(target)
  } else if after {
    After(target)
  } else {
    Before(target)
  }
}

///|
/// Pointer-only interop: geometry/preview are browser-owned; a successful drop
/// reports stable leaf IDs to the MoonBit command controller.
extern "js" fn attach_drag(
  id : String,
  feedback : (String, String, String) -> DragFeedback,
  would_move : (String, String, Bool, String) -> Bool,
  callback : (String) -> Unit,
) -> DragBridge =
  #|(id,feedback,wouldMove,callback)=>{
  #| const abort=new AbortController(),options={signal:abort.signal};
  #| let drag=null,frame=0;
  #| const surface=()=>document.getElementById(id);
  #| const state=()=>document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.state;
  #| const emit=(kind,block='',target='',after=false,placement='')=>callback(JSON.stringify({kind,block,target,after,placement,left:0,top:0,right:0,bottom:0}));
  #| const clean=()=>{cancelAnimationFrame(frame);frame=0;drag?.observer?.disconnect();drag?.placeholder?.remove();drag?.markedSource?.removeAttribute('data-drag-source');drag?.feedback?.dispose();drag=null;};
  #| const nodeId=el=>el.dataset.blockId||el.dataset.quoteId||el.dataset.tableId;
  #| const find=block=>[...(surface()?.querySelectorAll('[data-block-id],[data-quote-id],[data-table-id]')||[])].find(el=>nodeId(el)===block);
  #| const item=block=>block?.parentElement?.matches('li')?block.parentElement:block;
  #| const blockBox=block=>item(block).closest('.blocks-code-container')||item(block);
  #| const markSource=(box,mode)=>{
  #|   if(drag.markedSource!==box)drag.markedSource?.removeAttribute('data-drag-source');
  #|   drag.markedSource=box;
  #|   if(!mode)box.removeAttribute('data-drag-source');
  #|   else if(box.dataset.dragSource!==mode)box.dataset.dragSource=mode;
  #| };
  #| const moves=plan=>wouldMove(drag.source,plan.target,plan.after,plan.placement);
  #| const valid=()=>{const current=state();return current&&!current.readOnly&&!current.composing&&find(drag.source);};
  #| const anchored=plan=>plan?.anchor.isConnected&&plan.element.parentElement===plan.parent&&plan.anchor.parentElement===plan.anchorParent;
  #| const displayed=()=>{
  #|   const {plan,placeholder}=drag;
  #|   return anchored(plan)&&placeholder.parentElement===plan.anchorParent&&
  #|     (plan.after?plan.anchor.nextElementSibling:plan.anchor.previousElementSibling)===placeholder;
  #| };
  #| const placePlaceholder=()=>{
  #|   const {plan,placeholder}=drag;
  #|   if(plan.after)plan.anchor.after(placeholder);else plan.anchor.before(placeholder);
  #| };
  #| const resolveTarget=(root,source,sourceBox)=>{
  #|   const {x,y}=drag,owner=root.getBoundingClientRect();
  #|   const hit=document.elementFromPoint(x,y)?.closest('.blocks-surface');
  #|   if(hit&&hit!==root||x<owner.left-72||x>owner.right+32)return null;
  #|   const bounds=sourceBox.getBoundingClientRect();
  #|   if(x>=bounds.left&&x<=bounds.right&&y>=bounds.top&&y<=bounds.bottom)return {target:drag.source};
  #|   const sourceRow=item(source),sourceIsList=sourceRow!==source;
  #|   let target=null,best=Infinity;
  #|   for(const element of root.querySelectorAll('[data-block-id]')){
  #|     if(sourceRow.contains(element))continue;
  #|     const r=element.getBoundingClientRect(),clip=element.closest('.blocks-table-scroller')?.getBoundingClientRect();
  #|     if(clip&&(x<clip.left||x>clip.right||r.right<clip.left||r.left>clip.right))continue;
  #|     const horizontal=Math.max(r.left-x,0,x-r.right),distance=Math.hypot(horizontal,y-(r.top+r.bottom)/2);
  #|     if(distance<best){best=distance;target=element;}
  #|   }
  #|   // A container boundary is a real destination even if its only child is
  #|   // the source. The left gutter selects the outer scope of nested content.
  #|   let boundary=null;
  #|   for(const container of root.querySelectorAll('[data-block-container]')){
  #|     if(sourceRow.contains(container))continue;
  #|     const r=container.getBoundingClientRect(),top=Math.abs(y-r.top),bottom=Math.abs(y-r.bottom),distance=Math.min(top,bottom);
  #|     const outside=(y<r.top||y>r.bottom)&&x>=r.left-24&&x<=r.right+24;
  #|     if((!target||outside||x<=r.left+12)&&distance<best&&(!target||outside||distance<=24)){target=container;boundary=bottom<top;best=distance;}
  #|   }
  #|   if(!target)return null;
  #|   const r=target.getBoundingClientRect(),row=item(target),after=boundary??(y>(r.top+r.bottom)/2);
  #|   const nest=boundary===null&&after&&row!==target&&Number(target.dataset.listDepth)<8&&x>=r.left+110&&!source.matches('[data-block-atomic],.blocks-code-block,[data-block-container]');
  #|   let inset=0;
  #|   // A non-list block splits a list and takes the enclosing flow's width.
  #|   if(nest)inset=parseFloat(getComputedStyle(row.parentElement).paddingInlineStart);
  #|   else if(sourceIsList&&row===target)inset=parseFloat(getComputedStyle(sourceRow.parentElement).paddingInlineStart);
  #|   else if(!sourceIsList&&row!==target){
  #|     let list=row.parentElement;while(list.parentElement.matches('li'))list=list.parentElement.parentElement;
  #|     inset=list.getBoundingClientRect().left-r.left;
  #|   }
  #|   const anchor=nest?target:blockBox(target);
  #|   return {target:nodeId(target),element:target,parent:target.parentElement,anchor,anchorParent:anchor.parentElement,after,inset,list:sourceIsList||nest,placement:nest?'inside-list':'',scope:target.hasAttribute('data-block-container')?'container':'block'};
  #| };
  #| const showPlaceholder=plan=>{
  #|   const tag=plan.anchor.parentElement.matches('ol,ul')?'li':'div';
  #|   let placeholder=drag.placeholder;
  #|   if(placeholder?.localName!==tag){
  #|     placeholder=document.createElement(tag);drag.placeholder=placeholder;
  #|     placeholder.className='editor-drop-indicator';
  #|     placeholder.setAttribute('aria-hidden','true');placeholder.contentEditable='false';
  #|   }
  #|   placeholder.style.marginInlineStart=`${plan.inset}px`;
  #|   placeholder.toggleAttribute('data-list-item',plan.list);
  #|   const {dataset}=placeholder;
  #|   dataset.dropTarget=plan.target;dataset.dropAfter=String(plan.after);dataset.dropScope=plan.scope;dataset.dropPlacement=plan.placement;
  #|   placePlaceholder();
  #| };
  #| const paint=()=>{
  #|   frame=0;if(!drag?.active)return;
  #|   const source=valid();if(!source){clean();emit('dragcancel');return;}
  #|   const {x,y}=drag,scroll=window.scrollY;
  #|   if(y<48)window.scrollBy(0,-12);else if(y>innerHeight-48)window.scrollBy(0,12);
  #|   drag.feedback.move(x,y);
  #|   const shown=displayed();
  #|   if(drag.dirty||scroll!==window.scrollY||drag.plan&&!shown){
  #|     // Resolve new targets in the document layout before inserting temporary space.
  #|     drag.placeholder?.remove();
  #|     const box=blockBox(source),destination=resolveTarget(surface(),source,box),previous=drag.destination;
  #|     if(destination){
  #|       const same=previous?.target===destination.target&&previous.after===destination.after&&previous.placement===destination.placement;
  #|       destination.moves=destination.target!==drag.source&&(same?previous.moves:moves(destination));
  #|     }
  #|     drag.destination=destination;
  #|     drag.plan=destination?.moves?destination:null;
  #|     markSource(box,drag.plan?'true':destination?'origin':null);
  #|     if(drag.plan)showPlaceholder(drag.plan);
  #|     drag.dirty=false;
  #|   }
  #|   frame=requestAnimationFrame(paint);
  #| };
  #| document.addEventListener('pointerdown',event=>{
  #|   const handle=event.target.closest?.('[data-drag-handle],[data-block-drag]'),owner=handle?.dataset.editorOwner||handle?.closest('[data-editor-chrome]')?.dataset.editorChrome;
  #|   if(event.button!==0||owner!==id||state()?.readOnly||state()?.composing)return;
  #|   const source=handle.dataset.blockDrag||handle.closest('[data-block-rail]')?.dataset.blockRail;if(!source||!find(source))return;
  #|   clean();
  #|   drag={source,pointer:event.pointerId,startX:event.clientX,startY:event.clientY,x:event.clientX,y:event.clientY,active:false,plan:null,dirty:true};
  #| },{...options,capture:true});
  #| document.addEventListener('pointermove',event=>{
  #|   if(!drag||event.pointerId!==drag.pointer)return;
  #|   if(drag.x!==event.clientX||drag.y!==event.clientY)drag.dirty=true;
  #|   drag.x=event.clientX;drag.y=event.clientY;
  #|   if(!drag.active&&Math.hypot(drag.x-drag.startX,drag.y-drag.startY)>6){
  #|     if(!valid()){clean();return;}drag.active=true;
  #|     drag.feedback=feedback(id,drag.source,'block');
  #|     // A keyed editor render may move its children past the transient slot.
  #|     drag.observer=new MutationObserver(records=>{
  #|       // Recheck destinations after real editor changes, ignoring our slot.
  #|       if(records.some(record=>record.type==='attributes'||[...record.addedNodes,...record.removedNodes].some(node=>node.nodeType===1&&!node.classList.contains('editor-drop-indicator')))){
  #|         drag.destination=null;drag.dirty=true;
  #|       }
  #|       if(!drag?.plan||displayed())return;
  #|       if(anchored(drag.plan))placePlaceholder();else drag.dirty=true;
  #|     });
  #|     drag.observer.observe(surface(),{childList:true,subtree:true,attributeFilter:['data-list-depth']});
  #|     emit('dragstart',drag.source);frame=requestAnimationFrame(paint);
  #|   }
  #|   if(drag.active)event.preventDefault();
  #| },{...options,capture:true});
  #| document.addEventListener('pointerup',event=>{
  #|   if(!drag||event.pointerId!==drag.pointer)return;
  #|   if(!drag.active){clean();return;}
  #|   event.preventDefault();event.stopImmediatePropagation();
  #|   const {source,plan}=drag,allowed=valid()&&displayed()&&find(plan.target)===plan.element&&moves(plan);clean();
  #|   // Suppress the synthetic click after a completed drag, but preserve the
  #|   // handle's ordinary click-to-menu behavior below the drag threshold.
  #|   const blockClick=event=>{event.preventDefault();event.stopImmediatePropagation();};document.addEventListener('click',blockClick,{capture:true,once:true,signal:abort.signal});setTimeout(()=>document.removeEventListener('click',blockClick,true),0);
  #|   if(allowed){emit('drop',source,plan.target,plan.after,plan.placement);document.dispatchEvent(new CustomEvent('ourdocs-block-drop',{detail:{owner:id,source,target:plan.target,after:plan.after,placement:plan.placement,scope:plan.scope}}));}else emit('dragcancel');
  #| },{...options,capture:true});
  #| document.addEventListener('pointercancel',()=>{if(drag?.active){clean();emit('dragcancel');}else clean();},options);
  #| const updateDestination=()=>{if(drag)drag.dirty=true;};
  #| window.addEventListener('resize',updateDestination,options);
  #| window.addEventListener('scroll',updateDestination,{...options,capture:true,passive:true});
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
