///|
priv suberror Binding {
  Binding(String, String, @rabbita.Emit[Event], () -> Bool)
}

///|
pub fn subscription(
  id : String,
  owner : String,
  emit : @rabbita.Emit[Event],
  suspended~ : () -> Bool = () => false,
) -> @sub.Sub {
  @sub.custom_sub(
    "menu:" + id,
    Local,
    Binding(id, owner, emit, suspended),
    @sub.SubLoader(load),
  )
}

///|
fn load(payload : Error, scheduler : &@cmd.Scheduler) -> @sub.RunningSub? {
  guard payload is Binding(id, owner, emit, suspended) else { return None }
  let mut tagger = emit
  let bridge = attach(id, owner, suspended, @modal.sync_popup_sheet, raw => {
    if decode(raw) is Some(event) {
      scheduler.add(tagger(event))
    }
  })
  Some({
    unload: _ => detach(bridge),
    update_tagger: payload => {
      if payload is Binding(_, _, next, _) {
        tagger = next
      }
    },
  })
}

///|
#derive(FromJson)
priv struct Wire {
  kind : String
  key : String
  item : String
  depth : Int32
  time : Double
}

///|
fn decode(raw : String) -> Event? {
  let wire : Wire = @json.from_json(@json.parse(raw)) catch { _ => return None }
  match wire.kind {
    "open" => Some(Open(wire.item, wire.key == "ArrowUp"))
    "preview" => Some(Preview(wire.item))
    "hover" => Some(Hover(wire.depth, wire.item))
    "enter-child" => Some(EnterChild(wire.depth, wire.item))
    "outside" => Some(Dismiss(false))
    "follow-link" => Some(Dismiss(true))
    "key" =>
      match wire.key {
        "ArrowDown" => Some(Next)
        "ArrowUp" => Some(Previous)
        "Home" => Some(First)
        "End" => Some(Last)
        "ArrowRight" => Some(OpenChild)
        "ArrowLeft" => Some(Parent)
        "Enter" | " " => Some(Activate)
        "Escape" => Some(Back)
        "Tab" => Some(Dismiss(false))
        _ => Some(Search(wire.key, wire.time))
      }
    _ => None
  }
}

///|
#external
priv type Bridge

///|
extern "js" fn attach(
  id : String,
  owner : String,
  suspended : () -> Bool,
  sync_popup_sheet : (@modal.PopupSheetElement, String, Bool) -> Unit,
  callback : (String) -> Unit,
) -> Bridge =
  #|(id,owner,suspended,syncPopupSheet,callback)=>{
  #| const abort=new AbortController(),options={signal:abort.signal};
  #| const root=()=>document.getElementById(id),host=()=>document.getElementById(owner);
  #| const triggerLocks=document[Symbol.for('ourdocs.menu.trigger-locks.v1')] ||= new Map();
  #| const locked=()=>{const surface=document.querySelector('[data-hover-lock]');if(surface)return surface;for(const [key,value] of triggerLocks){if(!document.getElementById(key))triggerLocks.delete(key);else return value;}return null;};
  #| const compact = matchMedia('(max-width: 600px)');
  #| const acceptsSheet = menu => menu?.dataset.responsiveMenuSheet === 'true';
  #| const wantsSheet = menu => compact.matches && acceptsSheet(menu);
  #| const emit=(kind,extra={})=>callback(JSON.stringify({kind,key:'',item:'',depth:0,time:performance.now(),...extra}));
  #| let pointerX=null,pointerY=null,hoveredItem=null,hoverTimer=0,pendingTrigger=null,rootTrigger=null,triggerName='';
  #| const cancelHover=()=>{clearTimeout(hoverTimer);hoverTimer=0;pendingTrigger=null;};
  #| const clearTrigger=()=>{if(rootTrigger){rootTrigger.style.anchorName=triggerName;rootTrigger=null;}};
  #| document.addEventListener('pointerover',event=>{
  #|   const trigger=event.target.closest?.('[data-menu-trigger]');if(locked()||root()||trigger?.dataset.menuOpenOn||trigger?.dataset.menuTrigger!==id||(compact.matches&&trigger.closest('[data-editor-ui]'))||trigger.contains(event.relatedTarget)||event.buttons||trigger.disabled||suspended())return;
  #|   cancelHover();const target=trigger.dataset.menuTarget||'';pendingTrigger=trigger;
  #|   hoverTimer=setTimeout(()=>{hoverTimer=0;pendingTrigger=null;if(!locked()&&!root()&&trigger.isConnected&&trigger.dataset.menuTarget===target&&!suspended()&&!document.documentElement.classList.contains('editor-is-dragging')&&(!root()||root().dataset.menuTarget!==target))emit('preview',{item:target});},400);
  #| },options);
  #| document.addEventListener('pointerout',event=>{if(pendingTrigger?.contains(event.target)&&!pendingTrigger.contains(event.relatedTarget))cancelHover();},options);
  #| document.addEventListener('pointercancel',cancelHover,options);
  #| window.addEventListener('blur',cancelHover,options);
  #| document.addEventListener('keydown',event=>{
  #|   cancelHover();const trigger=event.target.closest?.('[data-menu-trigger]');
  #|   if(trigger?.dataset.menuTrigger===id&&trigger.dataset.menuOpenOn!=='host'&&['ArrowDown','ArrowUp'].includes(event.key)&&!event.altKey&&!event.ctrlKey&&!event.metaKey&&!event.shiftKey&&!event.isComposing&&!suspended()){event.preventDefault();event.stopImmediatePropagation();emit('open',{item:trigger.dataset.menuTarget||'',key:event.key});return;}
  #|   const menu=root();if(!menu||suspended()||event.isComposing||event.keyCode===229)return;
  #|   if(event.target.closest?.('[data-ui-selectable]')&&!['Escape','Tab'].includes(event.key))return;
  #|   if(!menu.contains(event.target)&&!host()?.contains(event.target))return;
  #|   if(menu.dataset.menuFocus==='pointer'&&host()?.contains(event.target)&&!menu.contains(event.target)&&(event.key.length===1||['Backspace','Delete'].includes(event.key)||event.ctrlKey||event.metaKey||event.altKey||event.shiftKey&&event.key.startsWith('Arrow'))){emit('outside');return;}
  #|   if(event.ctrlKey||event.metaKey||event.altKey)return;
  #|   const suggestion=menu.dataset.menuMode==='suggestions';
  #|   const navigation=['ArrowDown','ArrowUp','Home','End','Enter','Escape','Tab'];
  #|   const handled=navigation.includes(event.key)||!suggestion&&(['ArrowLeft','ArrowRight',' '].includes(event.key)||event.key.length===1);
  #|   if(!handled)return;
  #|   if(event.key!=='Tab')event.preventDefault();
  #|   event.stopImmediatePropagation();
  #|   hoveredItem=null;
  #|   if(event.key==='Enter'||event.key===' '){
  #|     const panel=event.target.closest?.('[data-menu-depth]');
  #|     const item=document.getElementById(panel?.getAttribute('aria-activedescendant')||'')
  #|       ?? panel?.querySelector(':scope > .ui-menu-items > [data-menu-item]:not([aria-disabled="true"])');
  #|     if(item instanceof HTMLAnchorElement&&menu.contains(item)){item.click();return;}
  #|   }
  #|   emit('key',{key:event.key});
  #| },{...options,capture:true});
  #| document.addEventListener('click',event=>{
  #|   if(event.button!==0||event.altKey||event.ctrlKey||event.metaKey||event.shiftKey)return;
  #|   const menu = root(), parent = event.target.closest?.('[data-menu-default]');
  #|   if (menu?.hasAttribute('data-menu-sheet') && parent && menu.contains(parent)) {
  #|     event.preventDefault();
  #|     event.stopImmediatePropagation();
  #|     emit('enter-child', { item: parent.dataset.menuItem, depth: Number(parent.closest('[data-menu-depth]').dataset.menuDepth) });
  #|     return;
  #|   }
  #|   const item=event.target.closest?.('a[data-menu-item]');
  #|   if(item&&root()?.contains(item))emit('follow-link');
  #| },{...options,capture:true});
  #| document.addEventListener('pointermove',event=>{
  #|   const moved=event.clientX!==pointerX||event.clientY!==pointerY;pointerX=event.clientX;pointerY=event.clientY;if(!moved)return;
  #|   const menu=root(),item=event.target.closest?.('[data-menu-item]');
  #|   if(menu?.hasAttribute('data-menu-sheet')||!menu?.contains(item)||item===hoveredItem||item.disabled)return;hoveredItem=item;
  #|   emit('hover',{item:item.dataset.menuItem,depth:Number(item.closest('[data-menu-depth]').dataset.menuDepth)});
  #| },options);
  #| document.addEventListener('pointerdown',event=>{
  #|   cancelHover();
  #|   const menu=root();
  #|   if(!menu||event.target.closest?.('[data-menu-trigger]')?.dataset.menuTrigger===id)return;
  #|   if (menu.hasAttribute('data-menu-sheet') && event.target === menu) {
  #|     const { left, top, right, bottom } = menu.getBoundingClientRect();
  #|     if (event.clientX < left || event.clientX > right || event.clientY < top || event.clientY > bottom) {
  #|       event.preventDefault();
  #|       emit('outside');
  #|       return;
  #|     }
  #|   }
  #|   if(menu.contains(event.target)){
  #|     if(event.pointerType !== 'touch' && !event.target.closest?.('[data-ui-selectable], a[data-menu-item]'))event.preventDefault();
  #|     return;
  #|   }
  #|   emit('outside');
  #| },{...options,capture:true});
  #| document.addEventListener('focusin',event=>{const menu=root();if(menu&&!menu.contains(event.target)&&!host()?.contains(event.target)&&event.target.closest?.('[data-menu-trigger]')?.dataset.menuTrigger!==id)emit('outside');},options);
  #| let frame=0;const schedule=()=>{if(!frame)frame=requestAnimationFrame(()=>{frame=0;sync();});};
  #| const native=CSS.supports('anchor-name','--menu-test')&&CSS.supports('anchor-scope','--menu-test')&&CSS.supports('position-area','bottom span-left')&&CSS.supports('top','anchor(top)')&&CSS.supports('position-try-fallbacks','flip-inline');
  #| const set=(element,key,value)=>{if(element.style.getPropertyValue(key)!==value)element.style.setProperty(key,value);};
  #| const syncSheet = (menu, sheet) => {
  #|   if (sheet && !menu.hasAttribute('data-menu-sheet')) {
  #|     menu.dataset.positioning = 'sheet';
  #|     menu.style.removeProperty('left');
  #|     menu.style.removeProperty('top');
  #|     menu.style.visibility = 'visible';
  #|   }
  #|   syncPopupSheet(menu, 'menu', sheet);
  #|   if (!sheet && menu.dataset.positioning === 'sheet') {
  #|     menu.removeAttribute('popover');
  #|     delete menu.dataset.positioning;
  #|   }
  #| };
  #| const sync=()=>{
  #|   const menu=root(),ownerEl=host();
  #|   if(!menu){triggerLocks.delete(id);clearTrigger();if(ownerEl?.getAttribute('aria-controls')===id){ownerEl.removeAttribute('aria-controls');ownerEl.removeAttribute('aria-expanded');ownerEl.removeAttribute('aria-activedescendant');}return;}
  #|   const sheet = wantsSheet(menu);
  #|   if (!sheet && (menu.hasAttribute('data-selection-offscreen') ||
  #|       menu.closest('[data-table-selection][data-selection-offscreen]'))) return;
  #|   if (sheet) menu.removeAttribute('data-menu-trigger-offscreen');
  #|   syncSheet(menu, sheet);
  #|   const panels=[menu,...menu.querySelectorAll('[data-menu-depth]')],suggestions=menu.dataset.menuMode==='suggestions';
  #|   const editorMenu = menu.classList.contains('editor-floating');
  #|   const pane = editorMenu && menu.closest('[data-editor-scrollport]');
  #|   const surface = pane && menu.closest('.blocks-surface');
  #|   let contentPositioned = !!pane && !menu.closest('[data-positioning="docked"]');
  #|   const viewport = window.visualViewport;
  #|   const bounds = pane ? pane.getBoundingClientRect() : null;
  #|   const paneLeft = pane ? bounds.left + pane.clientLeft : 0;
  #|   const paneTop = pane ? bounds.top + pane.clientTop : 0;
  #|   const leftEdge = Math.max(paneLeft, viewport?.offsetLeft ?? 0);
  #|   const topEdge = Math.max(paneTop, viewport?.offsetTop ?? 0);
  #|   const rightEdge = Math.min(pane ? paneLeft + pane.clientWidth : document.documentElement.clientWidth,
  #|     (viewport?.offsetLeft ?? 0) + (viewport?.width ?? innerWidth));
  #|   const bottomEdge = Math.min(pane ? paneTop + pane.clientHeight : innerHeight,
  #|     (viewport?.offsetTop ?? 0) + (viewport?.height ?? innerHeight));
  #|   if(menu.dataset.menuAnchor==='trigger'){
  #|     triggerLocks.set(id,{owner,target:menu.dataset.menuTarget});cancelHover();
  #|     const trigger=[...document.querySelectorAll('[data-menu-trigger]')].find(el=>el.dataset.menuTrigger===id&&el.dataset.menuTarget===menu.dataset.menuTarget);
  #|     if(!trigger){menu.style.visibility='hidden';return;}
  #|     contentPositioned &&= !trigger.closest('[data-positioning="docked"]');
  #|     const anchored=native&&!contentPositioned&&menu.dataset.menuPositioning!=='fallback';
  #|     if (sheet) clearTrigger();
  #|     else {
  #|     const target = trigger.getBoundingClientRect();
  #|     const offscreen = contentPositioned && (target.bottom <= topEdge || target.top >= bottomEdge ||
  #|       target.right <= leftEdge || target.left >= rightEdge);
  #|     menu.toggleAttribute('data-menu-trigger-offscreen', offscreen);
  #|     if (offscreen) return;
  #|     menu.dataset.positioning = anchored ? 'anchor' : surface ? 'surface' : 'fallback';
  #|     if (contentPositioned) set(menu, '--editor-overlay-max-width', `${Math.max(0, rightEdge - leftEdge - 16)}px`);
  #|     const box = menu.getBoundingClientRect();
  #|     set(menu, '--ui-menu-width', `${box.width}px`);
  #|     set(menu, '--ui-menu-height', `${box.height}px`);
  #|     if(anchored){if(rootTrigger!==trigger){clearTrigger();rootTrigger=trigger;triggerName=trigger.style.anchorName;trigger.style.anchorName=`--${id}-trigger`;}set(menu,'--ui-menu-anchor',`--${id}-trigger`);}
  #|     else{
  #|       const host=surface||menu.offsetParent,base=host?.getBoundingClientRect();
  #|       const left=menu.dataset.menuAlign==='end'?target.right-box.width:target.left;
  #|       const above = target.top - box.height - 6, below = target.bottom + 6;
  #|       let top = below;
  #|       if (below + box.height > bottomEdge - 8) {
  #|         if (above >= topEdge + 8) top = above;
  #|         else if (!editorMenu) top = topEdge + 8;
  #|       }
  #|       const x=Math.max(leftEdge+8,Math.min(left,rightEdge-box.width-8));
  #|       set(menu,'left',`${x-(base?.left??0)+(host?.scrollLeft??0)}px`);
  #|       set(menu,'top',`${top-(base?.top??0)+(host?.scrollTop??0)}px`);
  #|     }
  #|     menu.style.visibility='visible';
  #|     }
  #|   }
  #|   for(const panel of panels){
  #|     if (sheet && panel.dataset.menuCurrent !== 'true') continue;
  #|     const active=document.getElementById(panel.getAttribute('aria-activedescendant'));
  #|     if(active&&panel.dataset.lastActive!==active.id){panel.dataset.lastActive=active.id;const list=active.parentElement,a=active.getBoundingClientRect(),b=list.getBoundingClientRect();if(a.top<b.top)list.scrollTop+=a.top-b.top;else if(a.bottom>b.bottom)list.scrollTop+=a.bottom-b.bottom;}
  #|     if(panel===menu)continue;
  #|     if (sheet) {
  #|       panel.style.visibility = 'visible';
  #|       continue;
  #|     }
  #|     const anchored = native && !contentPositioned;
  #|     panel.dataset.positioning=anchored?'anchor':surface?'surface':'fallback';
  #|     if (contentPositioned) set(panel, '--editor-overlay-max-width', `${Math.max(0, rightEdge - leftEdge - 16)}px`);
  #|     const box=panel.getBoundingClientRect();set(panel,'--ui-menu-height',`${box.height}px`);set(panel,'--ui-menu-width',`${box.width}px`);
  #|     if(!anchored){
  #|       const trigger=document.getElementById(panel.dataset.menuParentItem);if(!trigger)continue;
  #|       const target=trigger.getBoundingClientRect(),host=surface||panel.offsetParent,base=host.getBoundingClientRect();let left=target.right+4;if(left+box.width>rightEdge-8)left=target.left-box.width-4;
  #|       set(panel,'left',`${Math.max(leftEdge+8,Math.min(left,rightEdge-box.width-8))-base.left+host.scrollLeft}px`);
  #|       const end = target.bottom - box.height;
  #|       const top = editorMenu
  #|         ? target.top + box.height > bottomEdge - 8 && end >= topEdge + 8 ? end : target.top
  #|         : Math.max(topEdge + 8, Math.min(target.top, bottomEdge - box.height - 8));
  #|       set(panel, 'top', `${top - base.top + host.scrollTop}px`);
  #|     }
  #|     panel.style.visibility='visible';
  #|   }
  #|   const focused=panels.find(panel=>panel.dataset.menuDepth===menu.dataset.navigationDepth)||menu;
  #|   ownerEl?.setAttribute('aria-controls',id);ownerEl?.setAttribute('aria-expanded','true');
  #|   if(suggestions){const active=focused.getAttribute('aria-activedescendant');if(active)ownerEl?.setAttribute('aria-activedescendant',active);else ownerEl?.removeAttribute('aria-activedescendant');}
  #|   else if(menu.dataset.menuFocus!=='pointer'&&document.activeElement!==focused)focused.focus({preventScroll:true});
  #| };
  #| const resize=new ResizeObserver(schedule);let observed=[];
  #| const refresh=()=>{const menu=root(),panels=menu?[menu,...menu.querySelectorAll('[data-menu-depth]')]:[];if(panels.length!==observed.length||panels.some((panel,i)=>observed[i]!==panel)){resize.disconnect();observed=panels;panels.forEach(panel=>resize.observe(panel));}sync();};
  #| window.addEventListener('scroll', event => {
  #|   const pane = root()?.closest('[data-editor-scrollport]');
  #|   if (!native || (pane &&
  #|       pane.scrollTop >= -1 && pane.scrollTop <= pane.scrollHeight - pane.clientHeight + 1 &&
  #|       (event.target === pane || pane.contains(event.target)))) schedule();
  #| }, {...options,capture:true,passive:true});
  #| window.addEventListener('resize',schedule,options);
  #| window.visualViewport?.addEventListener('resize', () => { if (wantsSheet(root())) schedule(); }, options);
  #| window.visualViewport?.addEventListener('scroll', () => { if (wantsSheet(root())) schedule(); }, options);
  #| const registry=document[Symbol.for('ourdocs.menu.v1')] ||= new Map();registry.set(id,refresh);
  #| return {dispose(){cancelHover();clearTrigger();triggerLocks.delete(id);abort.abort();resize.disconnect();cancelAnimationFrame(frame);registry.delete(id);const el=host();if(el?.getAttribute('aria-controls')===id){el.removeAttribute('aria-controls');el.removeAttribute('aria-expanded');el.removeAttribute('aria-activedescendant');}}};
  #|}

///|
extern "js" fn detach(bridge : Bridge) -> Unit =
  #|bridge=>bridge.dispose()

///|
pub extern "js" fn sync(id : String) -> Unit =
  #|id=>document[Symbol.for('ourdocs.menu.v1')]?.get(id)?.()

///|
/// An open menu or a host hover-lock surface pins pointer-driven affordances.
/// Click/focus may deliberately transfer ownership; hover never does.
pub extern "js" fn trigger_hover_allowed() -> Bool =
  #|()=>{if(document.querySelector('[data-hover-lock],[data-ui-tooltip]:hover'))return false;const locks=document[Symbol.for('ourdocs.menu.trigger-locks.v1')];if(!locks)return true;for(const [id] of locks){if(document.getElementById(id))return false;locks.delete(id);}return true;}
