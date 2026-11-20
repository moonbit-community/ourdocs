///|
fn block_drop_command(
  source : String,
  target : String,
  after : Bool,
  placement : String,
  section : Bool,
) -> @core.Command {
  let destination : @core.BlockDestination = match placement {
    "replace-empty" => ReplaceEmpty(target)
    "after-heading-section" => AfterHeadingSection(target)
    _ if after => After(target)
    _ => Before(target)
  }
  if section {
    MoveHeadingSectionTo(source, destination)
  } else {
    MoveBlockTo(source, destination)
  }
}

///|
/// Pointer-only interop: geometry/preview are browser-owned; a successful drop
/// reports stable leaf IDs to the MoonBit command controller.
extern "js" fn attach_drag(
  id : String,
  feedback : (String, String, String) -> DragFeedback,
  would_move : (String, String, Bool, String, Bool) -> Bool,
  callback : (String) -> Unit,
) -> DragBridge =
  #|(id,feedback,wouldMove,callback)=>{
  #| const abort=new AbortController(),options={signal:abort.signal};
  #| let drag=null,frame=0,previewSource=null;
  #| const surface=()=>document.getElementById(id);
  #| const state=()=>document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.state;
  #| const handleSelector='[data-drag-handle],[data-block-drag]';
  #| const handleOwner=handle=>handle?.dataset.editorOwner||handle?.closest('[data-editor-chrome]')?.dataset.editorChrome;
  #| const handleSource=handle=>handle.dataset.blockDrag||handle.closest('[data-block-rail]')?.dataset.blockRail;
  #| const emit=(kind,block='',target='',after=false,placement='',section=false)=>callback(JSON.stringify({kind,block,target,after,placement,section}));
  #| const clearDestination=()=>{
  #|   drag?.placeholder?.remove();
  #|   if(drag?.plan?.placement==='replace-empty')drag.plan.element.removeAttribute('data-drop-placement');
  #| };
  #| const clearSource=()=>{
  #|   drag?.markedSource?.removeAttribute('data-drag-source');
  #|   drag?.markedSource?.style.removeProperty('--editor-drop-outline-start');
  #| };
  #| const clean=()=>{cancelAnimationFrame(frame);frame=0;drag?.observer?.disconnect();clearDestination();clearSource();drag?.feedback?.dispose();drag=null;};
  #| const nodeId=el=>el.dataset.blockId||el.dataset.quoteId||el.dataset.tableId;
  #| const find=block=>[...(surface()?.querySelectorAll('[data-block-id],[data-quote-id],[data-table-id]')||[])].find(el=>nodeId(el)===block);
  #| const item=block=>block?.parentElement?.matches('li')?block.parentElement:block;
  #| const blockBox=block=>{const row=item(block);return row.closest('.blocks-code-container')||row;};
  #| const targetRect=block=>(block.closest('[data-code-height-limited="true"]')||block).getBoundingClientRect();
  #| const listBounds=row=>{
  #|   let list=row.parentElement;
  #|   while(list.parentElement.matches('li'))list=list.parentElement.parentElement;
  #|   return list.getBoundingClientRect();
  #| };
  #| const listInset=row=>{
  #|   const flow=listBounds(row),bounds=row.getBoundingClientRect();
  #|   return getComputedStyle(row).direction==='rtl'?bounds.right-flow.right:flow.left-bounds.left;
  #| };
  #| const setOutlineInset=box=>{
  #|   if(box.matches('li'))box.style.setProperty('--editor-drop-outline-start',`${listInset(box)}px`);
  #| };
  #| const clearPreview=()=>{
  #|   if(!previewSource)return;
  #|   previewSource.removeAttribute('data-drag-source-preview');
  #|   previewSource.style.removeProperty('--editor-drop-outline-start');
  #|   previewSource=null;
  #| };
  #| const markSource=(box,mode)=>{
  #|   if(drag.markedSource!==box||!mode)clearSource();
  #|   drag.markedSource=box;
  #|   if(!mode)return;
  #|   if(mode==='origin')setOutlineInset(box);
  #|   else box.style.removeProperty('--editor-drop-outline-start');
  #|   if(box.dataset.dragSource!==mode)box.dataset.dragSource=mode;
  #| };
  #| const moves=plan=>wouldMove(drag.source,plan.target,plan.after,plan.placement,drag.section);
  #| const hidden=el=>el.closest('[data-folded-content]');
  #| const folded=el=>el.dataset.headingSection==='collapsed';
  #| const draggableSource=block=>{
  #|   const current=state();
  #|   if(!current||current.readOnly||current.composing)return null;
  #|   const source=find(block);
  #|   return source&&!hidden(source)&&!source.hasAttribute('data-empty-paragraph')?source:null;
  #| };
  #| const refreshPreview=()=>{
  #|   if(document.documentElement.classList.contains('editor-is-dragging')){clearPreview();return;}
  #|   const root=surface()?.closest('[data-editor-ui]');
  #|   const selector=':is([data-presence="shown"] [data-drag-handle]:not([aria-expanded="true"]), [data-block-drag])';
  #|   const handle=root?.querySelector(selector+':hover')||root?.querySelector(selector+':focus-visible');
  #|   const source=handle&&!handle.disabled&&getComputedStyle(handle).visibility==='visible'&&draggableSource(handleSource(handle));
  #|   const box=source?blockBox(source):null;
  #|   if(box!==previewSource){
  #|     clearPreview();
  #|     previewSource=box;
  #|     box?.setAttribute('data-drag-source-preview','');
  #|   }
  #|   if(box)setOutlineInset(box);
  #| };
  #| for(const event of ['pointerover','pointerout','focusin','focusout']){
  #|   document.addEventListener(event,({target})=>{
  #|     if(handleOwner(target.closest?.(handleSelector))===id)refreshPreview();
  #|   },options);
  #| }
  #| const anchored=plan=>plan?.anchor.isConnected&&plan.element.parentElement===plan.parent&&plan.anchor.parentElement===plan.anchorParent;
  #| const displayed=()=>{
  #|   const {plan,placeholder}=drag;
  #|   if(!anchored(plan)||hidden(plan.element))return false;
  #|   if(plan.placement==='replace-empty'){
  #|     return plan.element.hasAttribute('data-empty-paragraph')&&plan.element.dataset.dropPlacement===plan.placement;
  #|   }
  #|   if(plan.after&&folded(plan.element)!==(plan.placement==='after-heading-section'))return false;
  #|   return placeholder?.parentElement===plan.anchorParent&&
  #|     (plan.after?plan.anchor.nextElementSibling:plan.anchor.previousElementSibling)===placeholder;
  #| };
  #| const placePlaceholder=()=>{
  #|   const {plan,placeholder}=drag;
  #|   if(plan.after)plan.anchor.after(placeholder);else plan.anchor.before(placeholder);
  #| };
  #| const resolveTarget=(root,source,sourceBox)=>{
  #|   const {x,y}=drag,owner=root.getBoundingClientRect();
  #|   const hit=document.elementFromPoint(x,y),hitSurface=hit?.closest('.blocks-surface');
  #|   if(hitSurface&&hitSurface!==root||x<owner.left-72||x>owner.right+32)return null;
  #|   const bounds=sourceBox.getBoundingClientRect();
  #|   if(y>=bounds.top&&y<=bounds.bottom){
  #|     const horizontal=sourceBox.matches('li')?listBounds(sourceBox):bounds;
  #|     if(x>=horizontal.left&&x<=horizontal.right)return {target:drag.source};
  #|   }
  #|   // The empty row itself replaces; the surrounding gaps still insert.
  #|   const empty=hit?.closest('[data-empty-paragraph]');
  #|   if(hitSurface===root&&empty&&!sourceBox.contains(empty)){
  #|     const parent=empty.parentElement;
  #|     return {target:nodeId(empty),element:empty,parent,anchor:empty,anchorParent:parent,after:false,placement:'replace-empty',scope:'block'};
  #|   }
  #|   const sourceRow=item(source);
  #|   let target=null,best=Infinity;
  #|   for(const element of root.querySelectorAll('[data-block-id]')){
  #|     if(sourceRow.contains(element)||hidden(element))continue;
  #|     const r=targetRect(element),clip=element.closest('.blocks-table-scroller')?.getBoundingClientRect();
  #|     if(clip&&(x<clip.left||x>clip.right||r.right<clip.left||r.left>clip.right))continue;
  #|     const horizontal=Math.max(r.left-x,0,x-r.right),distance=Math.hypot(horizontal,y-(r.top+r.bottom)/2);
  #|     if(distance<best){best=distance;target=element;}
  #|   }
  #|   // A container boundary is a real destination even if its only child is
  #|   // the source. The left gutter selects the outer scope of nested content.
  #|   let boundary=null;
  #|   for(const container of root.querySelectorAll('[data-block-container]')){
  #|     if(sourceRow.contains(container)||hidden(container))continue;
  #|     const r=container.getBoundingClientRect(),top=Math.abs(y-r.top),bottom=Math.abs(y-r.bottom),distance=Math.min(top,bottom);
  #|     const outside=(y<r.top||y>r.bottom)&&x>=r.left-24&&x<=r.right+24;
  #|     if((!target||outside||x<=r.left+12)&&distance<best&&(!target||outside||distance<=24)){target=container;boundary=bottom<top;best=distance;}
  #|   }
  #|   if(!target)return null;
  #|   const r=targetRect(target),row=item(target),after=boundary??(y>(r.top+r.bottom)/2);
  #|   const anchor=blockBox(target),inset=row!==target?listInset(row):0;
  #|   const placement=after&&folded(target)?'after-heading-section':'';
  #|   return {target:nodeId(target),element:target,parent:target.parentElement,anchor,anchorParent:anchor.parentElement,after,inset,list:sourceRow!==source,placement,scope:target.hasAttribute('data-block-container')?'container':'block'};
  #| };
  #| const showDestination=plan=>{
  #|   if(plan.placement==='replace-empty'){
  #|     plan.element.dataset.dropPlacement=plan.placement;
  #|     return;
  #|   }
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
  #|   const source=draggableSource(drag.source);if(!source||folded(source)!==drag.section){clean();emit('dragcancel');return;}
  #|   const {x,y}=drag;
  #|   const scrolled = document[Symbol.for('ourdocs.blocks.input.v1')]?.scrollAtEdge(id, y, 48, 12);
  #|   drag.feedback.move(x,y);
  #|   const shown=displayed();
  #|   if(drag.dirty||scrolled||drag.plan&&!shown){
  #|     // Resolve new targets in the document layout before inserting temporary space.
  #|     clearDestination();
  #|     const box=blockBox(source),destination=resolveTarget(surface(),source,box),previous=drag.destination;
  #|     if(destination){
  #|       const same=previous&&previous.target===destination.target&&previous.after===destination.after&&previous.placement===destination.placement;
  #|       destination.moves=destination.target!==drag.source&&(same?previous.moves:moves(destination));
  #|     }
  #|     drag.destination=destination;
  #|     drag.plan=destination?.moves?destination:null;
  #|     markSource(box,drag.plan?'true':destination?'origin':null);
  #|     if(drag.plan)showDestination(drag.plan);
  #|     drag.dirty=false;
  #|   }
  #|   frame=requestAnimationFrame(paint);
  #| };
  #| document.addEventListener('pointerdown',event=>{
  #|   const handle=event.target.closest?.(handleSelector);
  #|   if(event.button!==0||handleOwner(handle)!==id)return;
  #|   const source=handleSource(handle);if(!source||!draggableSource(source))return;
  #|   clean();
  #|   drag={source,pointer:event.pointerId,startX:event.clientX,startY:event.clientY,x:event.clientX,y:event.clientY,active:false,plan:null,dirty:true};
  #| },{...options,capture:true});
  #| document.addEventListener('pointermove',event=>{
  #|   if(!drag||event.pointerId!==drag.pointer)return;
  #|   if(drag.x!==event.clientX||drag.y!==event.clientY)drag.dirty=true;
  #|   drag.x=event.clientX;drag.y=event.clientY;
  #|   if(!drag.active&&Math.hypot(drag.x-drag.startX,drag.y-drag.startY)>6){
  #|     const source=draggableSource(drag.source);
  #|     if(!source){clean();return;}
  #|     clearPreview();
  #|     drag.active=true;drag.section=folded(source);
  #|     drag.feedback=feedback(id,drag.source,'block');
  #|     // A keyed editor render may move its children past the transient slot.
  #|     drag.observer=new MutationObserver(records=>{
  #|       // Recheck destinations after real editor changes, ignoring our slot.
  #|       if(records.some(record=>record.type==='attributes'||[...record.addedNodes,...record.removedNodes].some(node=>node.nodeType===1&&!node.classList.contains('editor-drop-indicator')))){
  #|         drag.destination=null;drag.dirty=true;
  #|       }
  #|       if(!drag?.plan||displayed())return;
  #|       if(drag.plan.placement!=='replace-empty'&&anchored(drag.plan))placePlaceholder();else drag.dirty=true;
  #|     });
  #|     drag.observer.observe(surface(),{childList:true,subtree:true,attributeFilter:['data-list-depth','data-empty-paragraph','data-folded-content','data-heading-section']});
  #|     emit('dragstart',drag.source);frame=requestAnimationFrame(paint);
  #|   }
  #|   if(drag.active)event.preventDefault();
  #| },{...options,capture:true});
  #| document.addEventListener('pointerup',event=>{
  #|   if(!drag||event.pointerId!==drag.pointer)return;
  #|   if(!drag.active){clean();return;}
  #|   event.preventDefault();event.stopImmediatePropagation();
  #|   const {source,plan,section}=drag,block=draggableSource(source);
  #|   const allowed=block&&folded(block)===section&&displayed()&&find(plan.target)===plan.element&&moves(plan);clean();
  #|   // Suppress the synthetic click after a completed drag, but preserve the
  #|   // handle's ordinary click-to-menu behavior below the drag threshold.
  #|   const blockClick=event=>{event.preventDefault();event.stopImmediatePropagation();};document.addEventListener('click',blockClick,{capture:true,once:true,signal:abort.signal});setTimeout(()=>document.removeEventListener('click',blockClick,true),0);
  #|   if(allowed){emit('drop',source,plan.target,plan.after,plan.placement,section);document.dispatchEvent(new CustomEvent('ourdocs-block-drop',{detail:{owner:id,source,target:plan.target,after:plan.after,placement:plan.placement,scope:plan.scope}}));}else emit('dragcancel');
  #| },{...options,capture:true});
  #| document.addEventListener('pointercancel',()=>{if(drag?.active){clean();emit('dragcancel');}else clean();},options);
  #| const updateDestination=()=>{if(drag)drag.dirty=true;};
  #| window.addEventListener('resize',updateDestination,options);
  #| window.addEventListener('scroll',updateDestination,{...options,capture:true,passive:true});
  #| window.addEventListener('blur',()=>{clearPreview();if(drag?.active){clean();emit('dragcancel');}else clean();},options);
  #| document.addEventListener('keydown',event=>{if(drag?.active&&event.key==='Escape'){event.preventDefault();event.stopImmediatePropagation();clean();emit('dragcancel');}},{...options,capture:true});
  #| return {refreshPreview,dispose:()=>{abort.abort();clearPreview();clean();}};
  #|}

///|
#external
priv type DragBridge

///|
extern "js" fn refresh_drag_source_preview(bridge : DragBridge) -> Unit =
  #|(bridge)=>bridge.refreshPreview()

///|
extern "js" fn detach_drag(bridge : DragBridge) -> Unit =
  #|(bridge)=>bridge.dispose()
