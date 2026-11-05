///|
priv suberror ChromeBinding {
  ChromeBinding(String, @rabbita.Emit[ChromeMsg])
}

///|
#external
priv type ChromeBridge

///|
fn load_chrome(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is ChromeBinding(id, emit) else { return None }
  let mut tagger = emit
  let bridge = attach_chrome(id, raw => scheduler.add(tagger(Event(raw))))
  let drag = attach_drag(id, raw => scheduler.add(tagger(Event(raw))))
  Some({
    unload: _ => {
      detach_drag(drag)
      detach_chrome(bridge)
    },
    update_tagger: payload => {
      if payload is ChromeBinding(_, next) {
        tagger = next
      }
    },
  })
}

///|
extern "js" fn attach_chrome(
  id : String,
  callback : (String) -> Unit,
) -> ChromeBridge =
  #|(id, callback) => {
  #|  const abort = new AbortController(), options = {signal:abort.signal};
  #|  const surface = () => document.getElementById(id);
  #|  const root = () => document.querySelector(`[data-editor-chrome="${id}"]`);
  #|  const emit = (kind, extra={}) => callback(JSON.stringify({kind, block:'', target:'',after:false,left:0, top:0, right:0, bottom:0, ...extra}));
  #|  let hovered = null;
  #|  const inside = target => surface()?.contains(target) || root()?.contains(target);
  #|  const keys = event => {
  #|    const menu = root()?.querySelector('[data-command-menu]');
  #|    const input=document[Symbol.for('ourdocs.blocks.input.v1')];
  #|    if (event.isComposing || input?.entries.get(id)?.state.composing || input?.composing && input?.owner?.id===id) return;
  #|    const owner = inside(event.target);
  #|    if (!owner) return;
  #|    if (document.documentElement.classList.contains('editor-is-dragging'))return;
  #|    if (surface()?.contains(event.target) && (event.key==='Backspace'||event.key==='Delete'||event.key.length===1)) emit('changed');
  #|    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'k') { event.preventDefault(); event.stopImmediatePropagation(); emit('link'); return; }
  #|    if ((surface()?.contains(event.target)||event.target.closest?.('[data-drag-handle]'))&&event.altKey&&event.shiftKey&&['ArrowUp','ArrowDown'].includes(event.key)){event.preventDefault();event.stopImmediatePropagation();emit(event.key==='ArrowUp'?'moveup':'movedown',{block:event.target.closest?.('[data-block-rail]')?.dataset.blockRail||''});return;}
  #|    if (event.key === 'Escape') { event.preventDefault(); event.stopImmediatePropagation(); emit('escape'); return; }
  #|    if (menu && ['ArrowUp','ArrowDown','Enter','Tab','Home','End'].includes(event.key)) {
  #|      event.preventDefault(); event.stopImmediatePropagation(); emit(event.key);
  #|    }
  #|    if (!menu && surface()?.contains(event.target) && event.altKey && event.key === 'F10') { event.preventDefault(); event.stopImmediatePropagation(); emit('block'); }
  #|  };
  #|  document.addEventListener('keydown',keys,{...options,capture:true});
  #|  document.addEventListener('pointerdown',event=>{
  #|    const chrome = root();
  #|    if (chrome?.contains(event.target)) {
  #|      if (event.target.closest('button') && !event.target.closest('[data-link-dialog]')) event.preventDefault();
  #|      return;
  #|    }
  #|    if (surface()?.contains(event.target)) emit('surfaceclick');
  #|    else emit('outside');
  #|  },{...options,capture:true});
  #|  document.addEventListener('pointermove',event=>{
  #|    const element = event.target.closest?.('[data-block-id]');
  #|    if (element && surface()?.contains(element)) {
  #|      const rect = element.getBoundingClientRect();
  #|      hovered={left:rect.left,top:rect.top,bottom:rect.bottom};
  #|      emit('hover',{block:element.dataset.blockId,left:rect.left,top:rect.top,right:rect.right,bottom:rect.bottom});
  #|    } else if (!root()?.contains(event.target) && !(hovered && event.clientX>=hovered.left-64 && event.clientX<=hovered.left && event.clientY>=hovered.top && event.clientY<=hovered.bottom)) {hovered=null;emit('unhover');}
  #|  },options);
  #|  document.addEventListener('focusin',event=>{if(!inside(event.target))emit('outside');},options);
  #|  return {abort,id};
  #|}

///|
extern "js" fn detach_chrome(bridge : ChromeBridge) -> Unit =
  #|(bridge) => {bridge.abort.abort();const surface=document.getElementById(bridge.id);surface?.removeAttribute("aria-controls");surface?.removeAttribute("aria-activedescendant");surface?.removeAttribute("aria-expanded");}

///|
extern "js" fn chrome_owns_focus(id : String) -> Bool =
  #|(id) => { const root=document.querySelector(`[data-editor-chrome="${id}"]`); return !!root?.contains(document.activeElement); }

///|
extern "js" fn focus_link(id : String) -> Unit =
  #|(id) => { const input=document.querySelector(`[data-editor-chrome="${id}"] [data-link-dialog] input`); input?.focus(); input?.select(); }

///|
extern "js" fn place_surface(id : String) -> Unit =
  #|(id) => {
  #|  const root=document.querySelector(`[data-editor-chrome="${id}"]`);
  #|  const state=document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.state;
  #|  const owner=document.getElementById(id);
  #|  if(!state || state.readOnly || state.composing){owner?.removeAttribute('aria-controls');owner?.removeAttribute('aria-expanded');owner?.removeAttribute('aria-activedescendant');return;}
  #|  for(const panel of root?.querySelectorAll('[data-floating-panel]')||[]) {
  #|    const box=panel.getBoundingClientRect(), gap=8;
  #|    let left=Number(panel.dataset.anchorLeft),top=Number(panel.dataset.anchorTop),bottom=Number(panel.dataset.anchorBottom);
  #|    if(panel.dataset.floatingPanel==='selection')top=top-box.height-gap;
  #|    else top=bottom+gap;
  #|    if(top<gap)top=bottom+gap;
  #|    if(top+box.height>innerHeight-gap)top=Math.max(gap,Number(panel.dataset.anchorTop)-box.height-gap);
  #|    panel.style.left=`${Math.max(gap,Math.min(left,innerWidth-box.width-gap))}px`;
  #|    panel.style.top=`${Math.max(gap,top)}px`;
  #|    panel.style.visibility='visible';
  #|  }
  #|  const rail=root?.querySelector('[data-block-rail]');
  #|  if(rail){const left=Number(rail.dataset.left),compact=left<62;rail.dataset.compact=String(compact);rail.style.left=`${Math.max(0,left-(compact?28:58))}px`;rail.style.top=`${Number(rail.dataset.top)}px`;}
  #|  const menu=root?.querySelector('[data-command-menu]'), element=document.getElementById(id);
  #|  if(menu){menu.id=`${id}-commands`;let i=0;for(const option of menu.querySelectorAll('[role=option]'))option.id=`${id}-option-${i++}`;element?.setAttribute('aria-controls',menu.id);element?.setAttribute('aria-expanded','true');const active=menu.querySelector('[aria-selected="true"]');if(active)element?.setAttribute('aria-activedescendant',active.id);active?.scrollIntoView({block:'nearest'});}
  #|  else{element?.removeAttribute('aria-controls');element?.removeAttribute('aria-activedescendant');element?.removeAttribute('aria-expanded');}
  #|}

///|
#derive(FromJson)
priv struct ChromeEvent {
  kind : String
  target : String
  after : Bool
  block : String
  left : Double
  top : Double
  right : Double
  bottom : Double
}

///|
extern "js" fn editor_focused(id : String) -> Bool =
  #|(id) => {const element=document.getElementById(id);return document.activeElement===element;}

///|
extern "js" fn is_composing(id : String) -> Bool =
  #|(id) => { const entry=document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id);return !entry || entry.state.composing || entry.state.readOnly; }

///|
fn panel_attrs(state : Chrome, kind : String) -> @html.Attrs {
  @html.Attrs::build()
  .data_set("floating-panel", kind)
  .data_set("anchor-left", state.anchor.left.to_string())
  .data_set("anchor-top", state.anchor.top.to_string())
  .data_set("anchor-bottom", state.anchor.bottom.to_string())
}

///|
extern "js" fn block_bounds(id : String, block : String) -> String =
  #|(id,block) => {const el=[...(document.getElementById(id)?.querySelectorAll('[data-block-id]')||[])].find(el=>el.dataset.blockId===block);const r=el?.getBoundingClientRect();return JSON.stringify(r?{left:r.left,top:r.top,right:r.right,bottom:r.bottom}:null);}

///|
fn decode_bounds(raw : String) -> AnchorRect? {
  try {
    let bounds : AnchorRect = @json.from_json(@json.parse(raw))
    Some(bounds)
  } catch {
    _ => None
  }
}
