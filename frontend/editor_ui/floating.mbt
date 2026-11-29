///|
/// Geometry interop bridges a logical selection to an out-of-flow DOM anchor.
/// The anchor shares the document's scroll chain; scrolling never rewrites it.
extern "js" fn attach_floating(
  id : String,
  sync_popup_sheet : (@modal.PopupSheetElement, String, Bool) -> Unit,
  refresh_drag_source_preview : () -> Unit,
) -> FloatingBridge =
  #|(id, syncPopupSheet, refreshDragSourcePreview) => {
  #| const key=Symbol.for('ourdocs.chrome.position.v1');
  #| const placements=document[key] ||= new Map();
  #| const abort=new AbortController(),options={signal:abort.signal};
  #| const native=CSS.supports('anchor-name','--editor-anchor')&&CSS.supports('anchor-scope','--editor-color-toolbar')&&CSS.supports('position-anchor','--editor-anchor')&&CSS.supports('position-area','bottom span-left')&&CSS.supports('top','anchor(bottom)')&&CSS.supports('position-try-fallbacks','flip-block');
  #| const compact = matchMedia('(max-width: 600px)');
  #| const viewport = window.visualViewport;
  #| const name=`--${id}-floating`;
  #| let anchor=null,frame=0,disposed=false,rails=new Map(),railCounter=0;
  #| const set=(element,key,value)=>{if(element.style.getPropertyValue(key)!==value)element.style.setProperty(key,value);};
  #| const followsScrollport = owner => !!owner?.closest('[data-editor-scrollport]');
  #| const clearRail=()=>{for(const [block,value] of rails)block.style.anchorName=value.original;rails.clear();};
  #| const placeRail=(owner,root,state)=>{
  #|   const controls=[...(root?.querySelectorAll('[data-block-rail]')||[])],visible=new Set();
  #|   if(!owner||!state||state.readOnly||state.composing){clearRail();const shared=document[Symbol.for('ourdocs.rail-owner.v1')];if(shared?.id===id){shared.visible=false;shared.rect=null;}return;}
  #|   if(!controls.length){const shared=document[Symbol.for('ourdocs.rail-owner.v1')];if(shared?.id===id){shared.visible=false;shared.rect=null;}}
  #|   const anchored = native && !followsScrollport(owner);
  #|   for(const rail of controls){
  #|     const block=[...owner.querySelectorAll('[data-block-id],[data-quote-id],[data-table-id]')].find(element=>(element.dataset.blockId||element.dataset.quoteId||element.dataset.tableId)===rail.dataset.blockRail);
  #|     if(!block||block.closest('[data-folded-content]')){rail.style.visibility='hidden';continue;}
  #|     const header=block.closest('.blocks-code-frame')?.querySelector(':scope > .blocks-code-controls');
  #|     const target=header||block;
  #|     visible.add(target);
  #|     const shared=document[Symbol.for('ourdocs.rail-owner.v1')];
  #|     if(shared?.id!==id){rail.style.visibility='hidden';continue;}
  #|     const blockId=block.dataset.blockId||block.dataset.quoteId||block.dataset.tableId;
  #|     const initialized=!!rail.dataset.motionTarget,changed=rail.dataset.motionTarget!==blockId;
  #|     const previous=!initialized&&shared.visible?shared.rect:null;
  #|     const rect=target.getBoundingClientRect();
  #|     let edge=rect.left-(block.hasAttribute('data-list-depth')?26:0);
  #|     // Container and child handles retain their own nested gutter coordinate.
  #|     const railStyle=getComputedStyle(rail);
  #|     const gap=parseFloat(railStyle.getPropertyValue('--editor-rail-hover-gap'))||6;
  #|     const fold=block.querySelector(':scope > [data-heading-toggle]')?.getBoundingClientRect();
  #|     if(fold)edge=fold.left;
  #|     const compact=fold&&edge<36+gap?'grip':String(!rail.querySelector('[data-drag-handle]')||edge<62);
  #|     const trailing=fold&&edge<24;
  #|     const trailingRoom=trailing?document.documentElement.clientWidth-rect.right:0;
  #|     rail.dataset.compact=compact;
  #|     if(trailing){
  #|       const gripWidth=parseFloat(railStyle.getPropertyValue('--blocks-drag-grip-width'));
  #|       set(rail,'--editor-rail-grip-width',`${Math.min(gripWidth,Math.max(16,trailingRoom))}px`);
  #|     }else{
  #|       rail.style.removeProperty('--editor-rail-grip-width');
  #|     }
  #|     const width=rail.offsetWidth;
  #|     const leadingGap=compact==='grip'?Math.min(gap,Math.max(0,edge-width)):gap;
  #|     const left=trailing?rect.right+Math.min(gap,Math.max(0,trailingRoom-width)):edge-width-leadingGap;
  #|     const offset=rect.left-left;
  #|     const y=fold?(fold.height-rail.offsetHeight)/2:target===block?0:(rect.height-rail.offsetHeight)/2;
  #|     rail.toggleAttribute('data-trailing-rail',!!trailing);
  #|     rail.dataset.positioning=anchored?'anchor':'fallback';
  #|     // Only a new editor owner needs an explicit starting position. Repeated
  #|     // target changes keep one CSS transition and the browser's current value.
  #|     if(previous){
  #|       rail.dataset.motion='enter';
  #|       const host=anchored?null:rail.offsetParent,base=host?.getBoundingClientRect();
  #|       set(rail,'left',`${previous.left-(base?.left||0)+(host?.scrollLeft||0)}px`);
  #|       set(rail,'top',`${previous.top-(base?.top||0)+(host?.scrollTop||0)}px`);
  #|       rail.getBoundingClientRect();
  #|     }
  #|     if(changed){rail.dataset.motionTarget=blockId;rail.dataset.motion=initialized||previous?'move':'enter';}
  #|     if(anchored){
  #|       if(!rails.has(target)){const anchor=`${name}-block-${++railCounter}`;rails.set(target,{original:target.style.anchorName,anchor});target.style.anchorName=anchor;}
  #|       set(rail,'--editor-anchor',rails.get(target).anchor);set(rail,'--editor-rail-offset',`${offset}px`);set(rail,'--editor-rail-y',`${y}px`);
  #|       rail.style.removeProperty('left');rail.style.removeProperty('top');
  #|     }else{
  #|       const host=rail.offsetParent,base=host.getBoundingClientRect();
  #|       set(rail,'left',`${Math.max(0,rect.left-offset)-base.left+host.scrollLeft}px`);set(rail,'top',`${rect.top+y-base.top+host.scrollTop}px`);
  #|     }
  #|     rail.style.visibility='visible';
  #|     const current=rail.getBoundingClientRect();
  #|     shared.visible=true;shared.element=rail;shared.rect={left:current.left,top:current.top,width:current.width,height:current.height};
  #|   }
  #|   for(const [block,value] of rails){if(!visible.has(block)){block.style.anchorName=value.original;rails.delete(block);}}
  #| };
  #| const place=()=>{
  #|   if(disposed)return;
  #|   const owner=document.getElementById(id),root=document.querySelector(`[data-editor-chrome="${id}"]`);
  #|   const state=document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.state;
  #|   placeRail(owner,root,state);
  #|   refreshDragSourcePreview();
  #|   const panel=root?.querySelector('[data-floating-panel]');
  #|   if (root && compact.matches) {
  #|     const bottom = viewport ? Math.max(0, innerHeight - viewport.offsetTop - viewport.height) : 0;
  #|     set(root, '--editor-viewport-inset', `${bottom}px`);
  #|     root.toggleAttribute('data-editor-keyboard-inset', bottom > 0);
  #|   }
  #|   if(!owner||!state||state.readOnly||state.composing||!panel){anchor?.remove();anchor=null;return;}
  #|   const results = panel.querySelector('[data-emoji-results]');
  #|   if (results && results.dataset.emojiResults !== results.dataset.scrollView) {
  #|     results.dataset.scrollView = results.dataset.emojiResults;
  #|     results.scrollTop = 0;
  #|   }
  #|   if (panel.hasAttribute('data-emoji-picker')) {
  #|     syncPopupSheet(panel, 'editor', compact.matches);
  #|     if (compact.matches) {
  #|       anchor?.remove();
  #|       anchor = null;
  #|       panel.dataset.positioning = 'sheet';
  #|       panel.style.removeProperty('left');
  #|       panel.style.removeProperty('top');
  #|       panel.style.visibility = 'visible';
  #|       return;
  #|     }
  #|     panel.removeAttribute('popover');
  #|   }
  #|   if(panel.dataset.menuAnchor==='trigger' || compact.matches && panel.dataset.responsiveMenuSheet === 'true'){anchor?.remove();anchor=null;return;}
  #|   if (compact.matches && panel.dataset.floatingPanel === 'selection') {
  #|     anchor?.remove();
  #|     anchor = null;
  #|     panel.dataset.positioning = 'docked';
  #|     panel.style.removeProperty('left');
  #|     panel.style.removeProperty('top');
  #|     panel.style.visibility = 'visible';
  #|     const colors = root.querySelector('[data-color-dialog]');
  #|     if (colors) {
  #|       colors.dataset.positioning = 'sheet';
  #|       colors.style.removeProperty('left');
  #|       colors.style.removeProperty('top');
  #|       colors.style.visibility = 'visible';
  #|       syncPopupSheet(colors, 'editor', true);
  #|     }
  #|     return;
  #|   }
  #|   const block=panel.dataset.anchorBlock;
  #|   const target=block?[...owner.querySelectorAll('[data-block-id]')].find(element=>element.dataset.blockId===block):null;
  #|   const link=panel.dataset.linkBlock&&[...owner.querySelectorAll('a[data-block-link]')].find(a=>a.dataset.blockLink===panel.dataset.linkOffset&&a.closest('[data-block-id]')?.dataset.blockId===panel.dataset.linkBlock);
  #|   const due = panel.dataset.todoDueAnchor;
  #|   const dueAnchor = due && (owner.querySelector(`[data-todo-due="${CSS.escape(due)}"]`) ||
  #|     owner.querySelector(`[data-block-id="${CSS.escape(due)}"]`));
  #|   const rect=panel.hasAttribute('data-link-preview')?[...link?.getClientRects()||[]].at(-1):
  #|     dueAnchor?dueAnchor.getBoundingClientRect():block?target?.getBoundingClientRect():document[Symbol.for('ourdocs.blocks.input.v1')].geometry(id, Number(panel.dataset.emojiAnchor));
  #|   // Logical state can lead rendering by one frame. Keep a positioned form
  #|   // visible until geometry catches up; hiding its input drops native focus.
  #|   // New panels already start hidden in CSS until their first placement.
  #|   if(!rect)return;
  #|   const parent=owner.parentElement;
  #|   if(!anchor?.isConnected){anchor=document.createElement('span');anchor.className='editor-position-anchor';anchor.dataset.editorAnchor=id;anchor.setAttribute('aria-hidden','true');anchor.style.anchorName=name;parent.prepend(anchor);}
  #|   const base=parent.getBoundingClientRect();
  #|   // Content coordinates stay constant while any shared ancestor scrolls.
  #|   for(const [property,value] of Object.entries({left:rect.left-base.left+parent.scrollLeft,top:rect.top-base.top+parent.scrollTop,width:rect.right-rect.left,height:rect.bottom-rect.top}))set(anchor,property,`${Math.round(value*64)/64}px`);
  #|   // Absolute positioning keeps the pane's compositor-driven bounce.
  #|   const pane = owner.closest('[data-editor-scrollport]');
  #|   const anchored = native && !pane;
  #|   const bounds = pane?.getBoundingClientRect();
  #|   const topEdge = Math.max(0, bounds?.top ?? 0);
  #|   const bottomEdge = Math.min(viewport ? viewport.offsetTop + viewport.height : innerHeight, bounds?.bottom ?? innerHeight);
  #|   const leftEdge = Math.max(0, bounds?.left ?? 0);
  #|   const rightEdge = Math.min(innerWidth, bounds?.right ?? innerWidth);
  #|   panel.dataset.positioning=anchored?'anchor':'fallback';
  #|   set(panel,'--editor-anchor',name);
  #|   const box=panel.getBoundingClientRect(),backward=panel.dataset.floatingPanel==='selection'&&panel.dataset.selectionDirection==='backward',above=panel.dataset.floatingPanel==='selection'&&!backward;
  #|   set(panel,'--editor-panel-width',`${box.width}px`);
  #|   if(anchored&&(panel.dataset.menuMode==='suggestions'||panel.hasAttribute('data-emoji-picker'))){
  #|     const height=`${box.height}px`;
  #|     // Reset the browser's remembered fallback when filtering resizes the menu.
  #|     if(panel.style.getPropertyValue('--editor-panel-height')!==height){
  #|       set(panel,'--editor-panel-height',height);
  #|       panel.toggleAttribute('data-retry-anchor',!panel.hasAttribute('data-retry-anchor'));
  #|     }
  #|   }
  #|   if(!anchored){
  #|     const gap=8,host=panel.offsetParent,hostBox=host.getBoundingClientRect();
  #|     let top=above?rect.top-box.height-gap:rect.bottom+gap;
  #|     if(top<topEdge+gap)top=rect.bottom+gap;
  #|     if(top+box.height>bottomEdge-gap)top=Math.max(topEdge+gap,rect.top-box.height-gap);
  #|     set(panel,'left',`${Math.max(leftEdge+gap,Math.min(backward?rect.right-box.width:rect.left,rightEdge-box.width-gap))-hostBox.left+host.scrollLeft}px`);
  #|     set(panel,'top',`${Math.max(topEdge+gap,top)-hostBox.top+host.scrollTop}px`);
  #|   }
  #|   set(panel,'visibility','visible');
  #|   // Native color panels use their toolbar's scoped CSS anchor. Only the
  #|   // existing compatibility path computes independent popup coordinates.
  #|   const colors=root.querySelector('[data-color-dialog]');
  #|   if (colors) {
  #|     syncPopupSheet(colors, 'editor', false);
  #|     colors.removeAttribute('popover');
  #|     colors.dataset.positioning=anchored?'anchor':'fallback';
  #|   }
  #|   if(colors&&!anchored){
  #|     const toolbar=panel.querySelector('.editor-selection-toolbar').getBoundingClientRect(),trigger=panel.querySelector('.editor-color-split').getBoundingClientRect(),box=colors.getBoundingClientRect(),gap=6;
  #|     const host=colors.offsetParent,origin=host.getBoundingClientRect();
  #|     const top=toolbar.bottom+gap+box.height<=bottomEdge-8?toolbar.bottom+gap:Math.max(topEdge+8,toolbar.top-box.height-gap);
  #|     set(colors,'left',`${Math.max(leftEdge+8,Math.min(trigger.left,rightEdge-box.width-8))-origin.left+host.scrollLeft}px`);
  #|     set(colors,'top',`${top-origin.top+host.scrollTop}px`);
  #|   }
  #|   if(colors)set(colors,'visibility','visible');
  #| };
  #| const schedule=()=>{if(!frame&&!disposed)frame=requestAnimationFrame(()=>{frame=0;place();});};
  #| window.addEventListener('scroll', event => {
  #|   const owner = document.getElementById(id);
  #|   const pane = owner?.closest('[data-editor-scrollport]');
  #|   if (pane && (pane.scrollTop < -1 || pane.scrollTop > pane.scrollHeight - pane.clientHeight + 1)) return;
  #|   if (!native || (pane && (event.target === pane || pane.contains(event.target)))) schedule();
  #| }, {...options,capture:true,passive:true});
  #| window.addEventListener('resize',schedule,options);
  #| compact.addEventListener('change', schedule, options);
  #| viewport?.addEventListener('resize', schedule, options);
  #| viewport?.addEventListener('scroll', schedule, options);
  #| const resize=new ResizeObserver(schedule);
  #| let observed=null,observedPanel=null,observedColors=null;
  #| const refresh=()=>{const element=document.getElementById(id),root=document.querySelector(`[data-editor-chrome="${id}"]`),panel=root?.querySelector('[data-floating-panel]'),colors=root?.querySelector('[data-color-dialog]');if(element!==observed||panel!==observedPanel||colors!==observedColors){resize.disconnect();observed=element;observedPanel=panel;observedColors=colors;if(element)resize.observe(element);if(panel)resize.observe(panel);if(colors&&(!native||followsScrollport(element)))resize.observe(colors);}place();};
  #| const api={place:refresh,dispose:()=>{disposed=true;const shared=document[Symbol.for('ourdocs.rail-owner.v1')];if(shared?.id===id){shared.visible=false;shared.rect=null;}abort.abort();resize.disconnect();cancelAnimationFrame(frame);anchor?.remove();clearRail();placements.delete(id);}};
  #| placements.set(id,api);schedule();return api;
  #|}

///|
#external
priv type FloatingBridge

///|
extern "js" fn detach_floating(bridge : FloatingBridge) -> Unit =
  #|(bridge)=>bridge.dispose()
