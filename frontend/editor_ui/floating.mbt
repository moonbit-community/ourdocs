///|
/// Geometry interop bridges a logical selection to an out-of-flow DOM anchor.
/// The anchor shares the document's scroll chain; scrolling never rewrites it.
extern "js" fn attach_floating(
  id : String,
  overlay_viewport : OverlayViewport,
  sync_popup_sheet : (@modal.PopupSheetElement, String, Bool) -> Unit,
  refresh_drag_source_preview : () -> Unit,
) -> FloatingBridge =
  #|(id, overlayViewport, syncPopupSheet, refreshDragSourcePreview) => {
  #| const key=Symbol.for('ourdocs.chrome.position.v1');
  #| const placements=document[key] ||= new Map();
  #| const abort=new AbortController(),options={signal:abort.signal};
  #| const native=CSS.supports('anchor-name','--editor-anchor')&&CSS.supports('anchor-scope','--editor-color-toolbar')&&CSS.supports('position-anchor','--editor-anchor')&&CSS.supports('position-area','bottom span-left')&&CSS.supports('top','anchor(bottom)')&&CSS.supports('position-try-fallbacks','flip-block');
  #| const compact = matchMedia('(max-width: 600px)');
  #| const mobileKeyboard = matchMedia('(max-width: 820px) and (pointer: coarse)');
  #| const viewport = window.visualViewport;
  #| const virtualKeyboard = navigator.virtualKeyboard;
  #| const name=`--${id}-floating`;
  #| let anchor=null,frame=0,disposed=false,rails=new Map(),railCounter=0;
  #| const set=(element,key,value)=>{if(element.style.getPropertyValue(key)!==value)element.style.setProperty(key,value);};
  #| const followsScrollport = owner => !!owner?.closest('[data-editor-scrollport]');
  #| const clearRail=()=>{for(const [block,value] of rails)block.style.anchorName=value.original;rails.clear();};
  #| const placeRail=(owner,root,state,scrolling)=>{
  #|   const controls=[...(root?.querySelectorAll('[data-block-rail]')||[])],visible=new Set();
  #|   if(!owner||!state||state.readOnly||state.composing){clearRail();const shared=document[Symbol.for('ourdocs.rail-owner.v1')];if(shared?.id===id){shared.visible=false;shared.rect=null;}return;}
  #|   if(!controls.length){const shared=document[Symbol.for('ourdocs.rail-owner.v1')];if(shared?.id===id){shared.visible=false;shared.rect=null;}}
  #|   const pane = owner.closest('[data-editor-scrollport]');
  #|   for(const rail of controls){
  #|     const block=[...owner.querySelectorAll('[data-block-id],[data-quote-id],[data-table-id]')].find(element=>(element.dataset.blockId||element.dataset.quoteId||element.dataset.tableId)===rail.dataset.blockRail);
  #|     if(!block||block.closest('[data-folded-content]')){rail.style.visibility='hidden';continue;}
  #|     const diagram=block.closest('[data-mermaid-layout="preview"]');
  #|     const header=block.closest('.blocks-code-frame')?.querySelector(':scope > .blocks-code-controls');
  #|     const target=diagram||header||block;
  #|     visible.add(target);
  #|     const shared=document[Symbol.for('ourdocs.rail-owner.v1')];
  #|     if(shared?.id!==id){rail.style.visibility='hidden';continue;}
  #|     // Keep editor ownership in the DOM and paint the handle above scrollport clipping.
  #|     const topLayer = typeof rail.showPopover === 'function';
  #|     const anchored = native && (topLayer || !pane);
  #|     if (topLayer && !rail.matches(':popover-open')) {
  #|       rail.setAttribute('popover', 'manual');
  #|       rail.showPopover();
  #|     }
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
  #|     const y=fold?(fold.height-rail.offsetHeight)/2:diagram||target===block?0:(rect.height-rail.offsetHeight)/2;
  #|     if (pane) {
  #|       const bounds = overlayViewport(pane);
  #|       const top = rect.top + y;
  #|       if (top < bounds.top || top + rail.offsetHeight > bounds.bottom ||
  #|           rect.right <= bounds.left || rect.left >= bounds.right) {
  #|         rail.style.visibility = 'hidden';
  #|         shared.visible = false;
  #|         shared.rect = null;
  #|         continue;
  #|       }
  #|     }
  #|     rail.toggleAttribute('data-trailing-rail',!!trailing);
  #|     rail.dataset.positioning = anchored ? 'anchor' : topLayer ? 'viewport' : 'fallback';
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
  #|     else if (scrolling && !anchored && topLayer) rail.removeAttribute('data-motion');
  #|     if(anchored){
  #|       if(!rails.has(target)){const anchor=`${name}-block-${++railCounter}`;rails.set(target,{original:target.style.anchorName,anchor});target.style.anchorName=anchor;}
  #|       set(rail,'--editor-anchor',rails.get(target).anchor);set(rail,'--editor-rail-offset',`${offset}px`);set(rail,'--editor-rail-y',`${y}px`);
  #|       rail.style.removeProperty('left');rail.style.removeProperty('top');
  #|     }else{
  #|       const host = rail.offsetParent, base = host?.getBoundingClientRect();
  #|       set(rail, 'left', `${Math.max(0,left) - (base?.left ?? 0) + (host?.scrollLeft ?? 0)}px`);
  #|       set(rail, 'top', `${rect.top + y - (base?.top ?? 0) + (host?.scrollTop ?? 0)}px`);
  #|     }
  #|     rail.style.visibility='visible';
  #|     const current=rail.getBoundingClientRect();
  #|     shared.visible=true;shared.element=rail;shared.rect={left:current.left,top:current.top,width:current.width,height:current.height};
  #|   }
  #|   for(const [block,value] of rails){if(!visible.has(block)){block.style.anchorName=value.original;rails.delete(block);}}
  #| };
  #| const place=(scrolling=false)=>{
  #|   if(disposed)return;
  #|   const owner=document.getElementById(id),root=document.querySelector(`[data-editor-chrome="${id}"]`);
  #|   const state=document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.state;
  #|   placeRail(owner,root,state,scrolling);
  #|   refreshDragSourcePreview();
  #|   const panel=root?.querySelector('[data-floating-panel]');
  #|   const keyboardControls=root?.querySelector('.editor-mobile-keyboard-controls');
  #|   if(keyboardControls&&mobileKeyboard.matches&&typeof keyboardControls.showPopover==='function'){
  #|     if(!keyboardControls.hasAttribute('popover'))keyboardControls.setAttribute('popover','manual');
  #|     if(root.dataset.mobileEditorFocused==='true'&&!keyboardControls.matches(':popover-open'))keyboardControls.showPopover();
  #|     else if(root.dataset.mobileEditorFocused!=='true'&&keyboardControls.matches(':popover-open'))keyboardControls.hidePopover();
  #|   }
  #|   const keyboardToolbar=root?.querySelector('[data-mobile-keyboard-toolbar]');
  #|   if(keyboardToolbar&&mobileKeyboard.matches&&typeof keyboardToolbar.showPopover==='function'){
  #|     if(!keyboardToolbar.hasAttribute('popover'))keyboardToolbar.setAttribute('popover','manual');
  #|     if(root.dataset.mobileKeyboardOpen==='true'&&!keyboardToolbar.matches(':popover-open'))keyboardToolbar.showPopover();
  #|     else if(root.dataset.mobileKeyboardOpen!=='true'&&keyboardToolbar.matches(':popover-open'))keyboardToolbar.hidePopover();
  #|   }
  #|   const entry=document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id);
  #|   const keyboardOpen=!!entry?.keyboardEnabled;
  #|   if (root && mobileKeyboard.matches) {
  #|     const layoutHeight=document.documentElement.clientHeight;
  #|     const visualTop=viewport?.offsetTop??0;
  #|     const visualBottom=viewport?Math.min(layoutHeight,visualTop+viewport.height):layoutHeight;
  #|     const keyboardBounds=virtualKeyboard?.boundingRect;
  #|     const keyboardBottom=keyboardBounds?.height?Math.min(layoutHeight,keyboardBounds.top):layoutHeight;
  #|     const bottom=Math.min(visualBottom,keyboardBottom);
  #|     const effectiveInset=Math.max(0,layoutHeight-bottom);
  #|     set(root, '--editor-viewport-inset', `${effectiveInset}px`);
  #|     root.toggleAttribute('data-editor-keyboard-inset', effectiveInset > 0);
  #|     const viewportShrink=entry?.keyboardEnabled&&entry.keyboardViewportBaseline
  #|       ?entry.keyboardViewportBaseline-(viewport?.height??layoutHeight):0;
  #|     if(entry?.keyboardEnabled&&viewportShrink>112)entry.keyboardViewportObserved=true;
  #|     const viewportDelta=entry?.keyboardEnabled&&entry.keyboardViewportBaseline
  #|       ?entry.keyboardViewportBaseline-(viewport?.height??layoutHeight):0;
  #|     const keyboardVisible=entry?.keyboardViewportObserved
  #|       ?viewportDelta>64
  #|       :keyboardBounds?.height?keyboardBounds.height>96:viewportDelta>112;
  #|     document[Symbol.for('ourdocs.blocks.input.v1')]?.keyboardViewport?.(id, keyboardVisible);
  #|     if(keyboardControls)keyboardControls.dataset.mobileKeyboardOpen=root.dataset.mobileKeyboardOpen||'false';
  #|     if(keyboardToolbar?.matches(':popover-open')){
  #|       const toolbarHeight=keyboardToolbar.getBoundingClientRect().height;
  #|       const toolbarTop=bottom-toolbarHeight;
  #|       set(keyboardToolbar,'left','0px');set(keyboardToolbar,'right','0px');
  #|       set(keyboardToolbar,'top',`${toolbarTop}px`);set(keyboardToolbar,'bottom','auto');
  #|       if(keyboardControls?.matches(':popover-open')){
  #|         const toggle=keyboardControls.querySelector('[data-mobile-keyboard-toggle]');
  #|         const toggleHeight=toggle?.getBoundingClientRect().height||48;
  #|         set(keyboardControls,'top',`${Math.max(visualTop,toolbarTop-toggleHeight-8)}px`);
  #|         set(keyboardControls,'bottom','auto');
  #|       }
  #|     }
  #|     if(keyboardControls?.matches(':popover-open')&&root.dataset.mobileKeyboardOpen!=='true'){
  #|       keyboardControls.style.removeProperty('top');
  #|       keyboardControls.style.removeProperty('bottom');
  #|     }
  #|     if(keyboardOpen&&entry&&!entry.keyboardVisible&&effectiveInset>80&&
  #|         (document.activeElement===owner||document[Symbol.for('ourdocs.blocks.context.v1')]?.ownsFocus?.(owner))) {
  #|       document[Symbol.for('ourdocs.blocks.input.v1')]?.keyboardViewport?.(id,true);
  #|     }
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
  #|       panel.removeAttribute('data-selection-offscreen');
  #|       panel.style.removeProperty('left');
  #|       panel.style.removeProperty('top');
  #|       panel.style.visibility = 'visible';
  #|       return;
  #|     }
  #|   }
  #|   if(panel.dataset.menuAnchor==='trigger' || compact.matches && panel.dataset.responsiveMenuSheet === 'true'){anchor?.remove();anchor=null;return;}
  #|   if (compact.matches && panel.dataset.floatingPanel === 'selection') {
  #|     anchor?.remove();
  #|     anchor = null;
  #|     panel.dataset.positioning = 'docked';
  #|     panel.removeAttribute('data-selection-offscreen');
  #|     panel.style.removeProperty('left');
  #|     panel.style.removeProperty('top');
  #|     panel.style.visibility = 'visible';
  #|     const colors = root.querySelector('[data-color-dialog]');
  #|     if (colors) {
  #|       colors.dataset.positioning = 'sheet';
  #|       colors.removeAttribute('data-selection-offscreen');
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
  #|   const offset = Number(panel.dataset.caretOffset ?? panel.dataset.emojiAnchor);
  #|   const rect=panel.hasAttribute('data-link-preview')?[...link?.getClientRects()||[]].at(-1):
  #|     dueAnchor?dueAnchor.getBoundingClientRect():block?target?.getBoundingClientRect():document[Symbol.for('ourdocs.blocks.input.v1')].geometry(id, offset);
  #|   // Logical state can lead rendering by one frame. Keep a positioned form
  #|   // visible until geometry catches up; hiding its input drops native focus.
  #|   // New panels already start hidden in CSS until their first placement.
  #|   if(!rect)return;
  #|   if (panel.dataset.menuMode === 'suggestions' || panel.matches('[data-emoji-picker], .editor-datetime-popover')) {
  #|     if (panel.dataset.menuMode === 'suggestions') syncPopupSheet(panel, 'menu', false);
  #|     anchor?.remove();
  #|     anchor = null;
  #|     const { top, bottom, left, right } = overlayViewport(null);
  #|     const gap = 8;
  #|     panel.dataset.positioning = 'viewport';
  #|     panel.removeAttribute('data-selection-offscreen');
  #|     set(panel, '--ui-menu-available-width', `${Math.max(0, right - left - 2 * gap)}px`);
  #|     set(panel, '--ui-menu-available-height', `${Math.max(0, bottom - top - 2 * gap)}px`);
  #|     if (panel.showPopover && !panel.matches(':popover-open')) {
  #|       panel.setAttribute('popover', 'manual');
  #|       panel.showPopover();
  #|     }
  #|     const box = panel.getBoundingClientRect();
  #|     const below = rect.bottom + gap, above = rect.top - box.height - gap;
  #|     const maxTop = bottom - box.height - gap;
  #|     set(panel, 'left', `${Math.max(left + gap, Math.min(rect.left, right - box.width - gap))}px`);
  #|     set(panel, 'top', `${Math.max(top + gap, Math.min(below <= maxTop ? below : above, maxTop))}px`);
  #|     set(panel, 'visibility', 'visible');
  #|     return;
  #|   }
  #|   if (panel.hasAttribute('popover')) {
  #|     if (panel.hidePopover && panel.matches(':popover-open')) panel.hidePopover();
  #|     panel.removeAttribute('popover');
  #|   }
  #|   const selection = panel.dataset.floatingPanel === 'selection';
  #|   const pasteOptions = panel.hasAttribute('data-paste-options');
  #|   const colors = root.querySelector('[data-color-dialog]');
  #|   // Absolute positioning keeps the pane's compositor-driven bounce.
  #|   const pane = owner.closest('[data-editor-scrollport]');
  #|   const anchored = native && !pane && !pasteOptions;
  #|   const { top: topEdge, bottom: bottomEdge, left: leftEdge, right: rightEdge, vertical } = overlayViewport(pane);
  #|   const parent = owner.parentElement;
  #|   if(!anchor?.isConnected){anchor=document.createElement('span');anchor.className='editor-position-anchor';anchor.dataset.editorAnchor=id;anchor.setAttribute('aria-hidden','true');anchor.style.anchorName=name;parent.prepend(anchor);}
  #|   const base = parent.getBoundingClientRect();
  #|   // A range inside a horizontally scrolling table or code block can extend
  #|   // beyond its scrollport. The synthetic anchor must not copy that overflow.
  #|   const anchorLeft = Math.max(leftEdge, Math.min(rightEdge, rect.left));
  #|   const anchorRight = Math.max(anchorLeft, Math.min(rightEdge, rect.right));
  #|   // Content coordinates stay constant while any shared ancestor scrolls.
  #|   for(const [property,value] of Object.entries({left:anchorLeft-base.left+parent.scrollLeft,top:rect.top-base.top+parent.scrollTop,width:anchorRight-anchorLeft,height:rect.bottom-rect.top}))set(anchor,property,`${Math.round(value*64)/64}px`);
  #|   const gap = 8;
  #|   panel.dataset.positioning = anchored ? 'anchor' : 'fallback';
  #|   const followsVisibility = selection || panel.matches('[data-link-preview], [data-paste-options]');
  #|   const offscreen = followsVisibility && (rect.bottom <= topEdge || rect.top >= bottomEdge ||
  #|     rect.right < leftEdge || rect.left >= rightEdge);
  #|   panel.toggleAttribute('data-selection-offscreen', offscreen);
  #|   colors?.toggleAttribute('data-selection-offscreen', offscreen);
  #|   if (offscreen) return;
  #|   if (!anchored) set(panel, '--editor-overlay-max-width', `${Math.max(0, rightEdge - leftEdge - 2 * gap)}px`);
  #|   set(panel, '--editor-anchor', name);
  #|   if (anchored) {
  #|     panel.style.removeProperty('left');
  #|     panel.style.removeProperty('top');
  #|   }
  #|   const box = panel.getBoundingClientRect();
  #|   set(panel,'--editor-panel-width',`${box.width}px`);
  #|   if(!anchored){
  #|     const host=panel.offsetParent,hostBox=host?.getBoundingClientRect()??{left:0,top:0};
  #|     const top = vertical(rect.top - box.height - gap, rect.bottom + gap, box.height,
  #|       selection || pasteOptions);
  #|     const left = pasteOptions
  #|       ? Math.max(leftEdge + gap, Math.min(Math.min(rightEdge, owner.getBoundingClientRect().right) - box.width - gap, rightEdge - box.width - gap))
  #|       : Math.max(leftEdge + gap, Math.min(rect.left, rightEdge - box.width - gap));
  #|     set(panel,'left',`${left-hostBox.left+(host?.scrollLeft||0)}px`);
  #|     set(panel, 'top', `${top - hostBox.top + (host?.scrollTop||0)}px`);
  #|   }
  #|   set(panel,'visibility','visible');
  #|   // Native color panels use their toolbar's scoped CSS anchor. Only the
  #|   // existing compatibility path computes independent popup coordinates.
  #|   if (colors) {
  #|     syncPopupSheet(colors, 'editor', false);
  #|     colors.removeAttribute('popover');
  #|     colors.dataset.positioning=anchored?'anchor':'fallback';
  #|     if (anchored) {
  #|       colors.style.removeProperty('left');
  #|       colors.style.removeProperty('top');
  #|     }
  #|   }
  #|   if(colors&&!anchored){
  #|     const toolbar=panel.querySelector('.editor-selection-toolbar').getBoundingClientRect(),trigger=panel.querySelector('.editor-color-split').getBoundingClientRect(),box=colors.getBoundingClientRect(),gap=6;
  #|     const host=colors.offsetParent,origin=host.getBoundingClientRect();
  #|     const top = vertical(toolbar.top - box.height - gap, toolbar.bottom + gap, box.height, false);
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
  #|   const target = event.target;
  #|   const contentPopup = observedPanel && (observedPanel.dataset.floatingPanel === 'selection' ||
  #|     observedPanel.hasAttribute('data-link-preview'));
  #|   const contentScroll = contentPopup &&
  #|     (target === document || target instanceof Element && (target.contains(owner) || owner?.contains(target)));
  #|   const rail = document[Symbol.for('ourdocs.rail-owner.v1')];
  #|   const railScroll = rail?.id === id && rail.element?.isConnected &&
  #|     (target === document || target instanceof Element && (target.contains(owner) || owner?.contains(target)));
  #|   // Scroll events run before paint. Update the JS-positioned handle there
  #|   // so it stays attached even when a frame callback was already queued.
  #|   if (railScroll && rail.element.dataset.positioning === 'viewport') {
  #|     const root = rail.element.closest('[data-editor-chrome]');
  #|     const state = document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.state;
  #|     placeRail(owner, root, state, true);
  #|   }
  #|   if (!native || (pane && (target === pane || pane.contains(target))) || contentScroll || railScroll) schedule();
  #| }, {...options,capture:true,passive:true});
  #| window.addEventListener('resize',schedule,options);
  #| compact.addEventListener('change', schedule, options);
  #| mobileKeyboard.addEventListener('change', schedule, options);
  #| viewport?.addEventListener('resize', schedule, options);
  #| viewport?.addEventListener('scroll', schedule, options);
  #| virtualKeyboard?.addEventListener('geometrychange', schedule, options);
  #| const resize=new ResizeObserver(schedule);
  #| const keyboardPoll=setInterval(()=>{
  #|   const entry=document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id);
  #|   if(mobileKeyboard.matches&&entry?.keyboardEnabled&&(entry.keyboardVisible||entry.keyboardViewportObserved))schedule();
  #| },250);
  #| let observed=null,observedPanel=null,observedColors=null;
  #| const refresh=()=>{const element=document.getElementById(id),root=document.querySelector(`[data-editor-chrome="${id}"]`),panel=root?.querySelector('[data-floating-panel]'),colors=root?.querySelector('[data-color-dialog]');if(element!==observed||panel!==observedPanel||colors!==observedColors){resize.disconnect();observed=element;observedPanel=panel;observedColors=colors;if(element)resize.observe(element);if(panel)resize.observe(panel);if(colors&&(!native||followsScrollport(element)))resize.observe(colors);}place();};
  #| const api={place:refresh,dispose:()=>{disposed=true;clearInterval(keyboardPoll);const shared=document[Symbol.for('ourdocs.rail-owner.v1')];if(shared?.id===id){shared.visible=false;shared.rect=null;}abort.abort();resize.disconnect();cancelAnimationFrame(frame);anchor?.remove();clearRail();placements.delete(id);}};
  #| placements.set(id,api);schedule();return api;
  #|}

///|
#external
priv type FloatingBridge

///|
extern "js" fn detach_floating(bridge : FloatingBridge) -> Unit =
  #|(bridge)=>bridge.dispose()
