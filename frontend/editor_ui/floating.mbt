///|
/// Geometry interop bridges a logical selection to an out-of-flow DOM anchor.
/// The anchor shares the document's scroll chain; scrolling never rewrites it.
extern "js" fn attach_floating(id : String) -> FloatingBridge =
  #|(id) => {
  #| const key=Symbol.for('ourdocs.chrome.position.v1');
  #| const placements=document[key] ||= new Map();
  #| const abort=new AbortController(),options={signal:abort.signal};
  #| const native=CSS.supports('anchor-name','--editor-anchor')&&CSS.supports('anchor-scope','--editor-color-toolbar')&&CSS.supports('position-anchor','--editor-anchor')&&CSS.supports('position-area','bottom span-left')&&CSS.supports('top','anchor(bottom)')&&CSS.supports('position-try-fallbacks','flip-block');
  #| const name=`--${id}-floating`;
  #| let anchor=null,frame=0,disposed=false,rails=new Map(),railCounter=0,railMotion=null;
  #| const reduceMotion=matchMedia('(prefers-reduced-motion: reduce)');
  #| const set=(element,key,value)=>{if(element.style.getPropertyValue(key)!==value)element.style.setProperty(key,value);};
  #| const clearRail=()=>{for(const [block,value] of rails)block.style.anchorName=value.original;rails.clear();};
  #| const placeRail=(owner,root,state)=>{
  #|   const controls=[...(root?.querySelectorAll('[data-block-rail]')||[])],visible=new Set();
  #|   if(!owner||!state||state.readOnly||state.composing){clearRail();const shared=document[Symbol.for('ourdocs.rail-owner.v1')];if(shared?.id===id){shared.visible=false;shared.rect=null;}return;}
  #|   if(!controls.length){railMotion?.cancel();railMotion=null;const shared=document[Symbol.for('ourdocs.rail-owner.v1')];if(shared?.id===id){shared.visible=false;shared.rect=null;}}
  #|   for(const rail of controls){
  #|     const block=[...owner.querySelectorAll('[data-block-id]')].find(element=>element.dataset.blockId===rail.dataset.blockRail);
  #|     if(!block)continue;visible.add(block);
  #|     const shared=document[Symbol.for('ourdocs.rail-owner.v1')];
  #|     if(shared?.id!==id){rail.style.visibility='hidden';continue;}
  #|     const changed=rail.dataset.motionTarget!==block.dataset.blockId,before=changed?(rail.dataset.motionTarget?rail.getBoundingClientRect():shared.visible?shared.rect:null):null;
  #|     if(changed){railMotion?.cancel();railMotion=null;}
  #|     const rect=block.getBoundingClientRect();
  #|     let edge=rect.left-(block.hasAttribute('data-list-depth')?26:0);
  #|     // The horizontal gutter starts outside the quote decoration; the leaf
  #|     // remains the vertical anchor so each quoted paragraph keeps its line.
  #|     for(let parent=block.parentElement;parent&&parent!==owner;parent=parent.parentElement){if(parent.matches('blockquote'))edge=Math.min(edge,parent.getBoundingClientRect().left);}
  #|     const compact=edge<62,offset=rect.left-edge+(compact?42:58);
  #|     rail.dataset.compact=String(compact);rail.dataset.positioning=native?'anchor':'fallback';
  #|     if(native){
  #|       if(!rails.has(block)){const anchor=`${name}-block-${++railCounter}`;rails.set(block,{original:block.style.anchorName,anchor});block.style.anchorName=anchor;}
  #|       set(rail,'--editor-anchor',rails.get(block).anchor);set(rail,'--editor-rail-offset',`${offset}px`);
  #|     }else{
  #|       const host=rail.offsetParent,base=host.getBoundingClientRect();
  #|       set(rail,'left',`${Math.max(0,rect.left-offset)-base.left+host.scrollLeft}px`);set(rail,'top',`${rect.top-base.top+host.scrollTop}px`);
  #|     }
  #|     rail.style.visibility='visible';
  #|     const targetRect=rail.getBoundingClientRect();
  #|     if(changed){
  #|       rail.dataset.motionTarget=block.dataset.blockId;
  #|       rail.dataset.motion=before?'move':'enter';
  #|       // A target change ends entrance feedback before translating the rail.
  #|       // New editor owners also inherit the existing visible handle's motion.
  #|       if(before)rail.querySelector('button')?.getAnimations().filter(animation=>['editor-handle-reveal','editor-surface-reveal'].includes(animation.animationName)).forEach(animation=>animation.cancel());
  #|       if(before&&before.width&&targetRect.width&&!reduceMotion.matches){
  #|         const dx=before.left-targetRect.left,dy=before.top-targetRect.top;
  #|         if(Math.abs(dx)+Math.abs(dy)>1){railMotion=rail.animate([{translate:`${dx}px ${dy}px`},{translate:'0px 0px'}],{duration:240,easing:'cubic-bezier(.16,1,.3,1)'});}
  #|       }
  #|     }
  #|     shared.visible=true;shared.element=rail;shared.rect={left:targetRect.left,top:targetRect.top,width:targetRect.width,height:targetRect.height};
  #|   }
  #|   for(const [block,value] of rails){if(!visible.has(block)){block.style.anchorName=value.original;rails.delete(block);}}
  #| };
  #| const place=()=>{
  #|   if(disposed)return;
  #|   const owner=document.getElementById(id),root=document.querySelector(`[data-editor-chrome="${id}"]`);
  #|   const state=document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.state;
  #|   placeRail(owner,root,state);
  #|   const panel=root?.querySelector('[data-floating-panel]');
  #|   if(!owner||!state||state.readOnly||state.composing||!panel){anchor?.remove();anchor=null;return;}
  #|   if(panel.dataset.menuAnchor==='trigger'){anchor?.remove();anchor=null;return;}
  #|   const block=panel.dataset.anchorBlock;
  #|   const target=block?[...owner.querySelectorAll('[data-block-id]')].find(element=>element.dataset.blockId===block):null;
  #|   const rect=block?target?.getBoundingClientRect():document[Symbol.for('ourdocs.blocks.input.v1')].geometry(id);
  #|   // Logical state can lead rendering by one frame. Keep a positioned form
  #|   // visible until geometry catches up; hiding its input drops native focus.
  #|   // New panels already start hidden in CSS until their first placement.
  #|   if(!rect)return;
  #|   const parent=owner.parentElement;
  #|   if(!anchor?.isConnected){anchor=document.createElement('span');anchor.className='editor-position-anchor';anchor.dataset.editorAnchor=id;anchor.setAttribute('aria-hidden','true');anchor.style.anchorName=name;parent.prepend(anchor);}
  #|   const base=parent.getBoundingClientRect();
  #|   // Content coordinates stay constant while any shared ancestor scrolls.
  #|   for(const [property,value] of Object.entries({left:rect.left-base.left+parent.scrollLeft,top:rect.top-base.top+parent.scrollTop,width:rect.right-rect.left,height:rect.bottom-rect.top}))set(anchor,property,`${Math.round(value*64)/64}px`);
  #|   panel.dataset.positioning=native?'anchor':'fallback';
  #|   set(panel,'--editor-anchor',name);
  #|   const box=panel.getBoundingClientRect(),backward=panel.dataset.floatingPanel==='selection'&&panel.dataset.selectionDirection==='backward',above=panel.dataset.floatingPanel==='selection'&&!backward;
  #|   set(panel,'--editor-panel-width',`${box.width}px`);
  #|   if(!native){
  #|     const gap=8,host=panel.offsetParent,hostBox=host.getBoundingClientRect();
  #|     let top=above?rect.top-box.height-gap:rect.bottom+gap;
  #|     if(top<gap)top=rect.bottom+gap;
  #|     if(top+box.height>innerHeight-gap)top=Math.max(gap,rect.top-box.height-gap);
  #|     set(panel,'left',`${Math.max(gap,Math.min(backward?rect.right-box.width:rect.left,innerWidth-box.width-gap))-hostBox.left+host.scrollLeft}px`);
  #|     set(panel,'top',`${Math.max(gap,top)-hostBox.top+host.scrollTop}px`);
  #|   }
  #|   set(panel,'visibility','visible');
  #|   // Native color panels use their toolbar's scoped CSS anchor. Only the
  #|   // existing compatibility path computes independent popup coordinates.
  #|   const colors=root.querySelector('[data-color-dialog]');
  #|   if(colors)colors.dataset.positioning=native?'anchor':'fallback';
  #|   if(colors&&!native){
  #|     const toolbar=panel.querySelector('.editor-selection-toolbar').getBoundingClientRect(),box=colors.getBoundingClientRect(),gap=6;
  #|     const host=colors.offsetParent,origin=host.getBoundingClientRect();
  #|     const top=toolbar.bottom+gap+box.height<=innerHeight-8?toolbar.bottom+gap:Math.max(8,toolbar.top-box.height-gap);
  #|     set(colors,'left',`${Math.max(8,Math.min(toolbar.right-box.width,innerWidth-box.width-8))-origin.left+host.scrollLeft}px`);
  #|     set(colors,'top',`${top-origin.top+host.scrollTop}px`);
  #|   }
  #|   if(colors)set(colors,'visibility','visible');
  #| };
  #| const schedule=()=>{if(!frame&&!disposed)frame=requestAnimationFrame(()=>{frame=0;place();});};
  #| if(!native)window.addEventListener('scroll',schedule,{...options,capture:true,passive:true});
  #| window.addEventListener('resize',schedule,options);
  #| const resize=new ResizeObserver(schedule);
  #| let observed=null,observedPanel=null,observedColors=null;
  #| const refresh=()=>{const element=document.getElementById(id),root=document.querySelector(`[data-editor-chrome="${id}"]`),panel=root?.querySelector('[data-floating-panel]'),colors=root?.querySelector('[data-color-dialog]');if(element!==observed||panel!==observedPanel||colors!==observedColors){resize.disconnect();observed=element;observedPanel=panel;observedColors=colors;if(element)resize.observe(element);if(panel)resize.observe(panel);if(colors&&!native)resize.observe(colors);}place();};
  #| const api={place:refresh,dispose:()=>{disposed=true;railMotion?.cancel();railMotion=null;const shared=document[Symbol.for('ourdocs.rail-owner.v1')];if(shared?.id===id){shared.visible=false;shared.rect=null;}abort.abort();resize.disconnect();cancelAnimationFrame(frame);anchor?.remove();clearRail();placements.delete(id);}};
  #| placements.set(id,api);schedule();return api;
  #|}

///|
#external
priv type FloatingBridge

///|
extern "js" fn detach_floating(bridge : FloatingBridge) -> Unit =
  #|(bridge)=>bridge.dispose()
