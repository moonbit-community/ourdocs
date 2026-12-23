///|
priv suberror ChromeBinding {
  ChromeBinding(@browser.Editor, @rabbita.Emit[ChromeMsg], @rabbita.Emit[Unit]?)
}

///|
#external
priv type ChromeBridge

///|
extern "js" fn is_empty_code_selected(id : String) -> Bool =
  #|id=>!!document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.state.selectedCode

///|
fn load_chrome(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is ChromeBinding(editor, emit, comment) else { return None }
  let id = editor.id
  let mut tagger = emit
  let mut would_move = editor.would_move_block
  let mut read = editor.read
  let mut comment = comment
  let bridge = attach_chrome(
    id,
    @menu.trigger_hover_allowed,
    repeat => {
      guard comment is Some(add) && commentable_selection(read()) else {
        return false
      }
      if !repeat {
        scheduler.add(add(()))
      }
      true
    },
    () => scheduler.add(tagger(MouseSelectionStarted)),
    () => scheduler.add(tagger(MouseSelectionFinished)),
    raw => scheduler.add(tagger(Event(raw))),
  )
  let drag = attach_drag(
    id,
    @browser.create_drop_indicator(),
    create_drag_feedback,
    (source, target, after, placement, section) => {
      would_move(block_drop_command(source, target, after, placement, section))
    },
    raw => scheduler.add(tagger(Event(raw))),
  )
  let floating = attach_floating(
    id,
    overlay_viewport(),
    @modal.sync_popup_sheet,
    () => refresh_drag_source_preview(drag),
  )
  Some({
    unload: _ => {
      detach_drag(drag)
      detach_floating(floating)
      detach_chrome(bridge)
    },
    update_tagger: payload => {
      if payload is ChromeBinding(next_editor, next, next_comment) {
        tagger = next
        would_move = next_editor.would_move_block
        read = next_editor.read
        comment = next_comment
      }
    },
  })
}

///|
extern "js" fn attach_chrome(
  id : String,
  hover_allowed : () -> Bool,
  comment_selection : (Bool) -> Bool,
  mouse_selection_started : () -> Unit,
  mouse_selection_finished : () -> Unit,
  callback : (String) -> Unit,
) -> ChromeBridge =
  #|(id, hoverAllowed, commentSelection, mouseSelectionStarted, mouseSelectionFinished, callback) => {
  #|  const abort = new AbortController(), options = {signal:abort.signal};
  #|  const surface = () => document.getElementById(id);
  #|  const root = () => document.querySelector(`[data-editor-chrome="${id}"]`);
  #|  const emit = (kind, extra={}) => callback(JSON.stringify({kind, block:'', target:'',after:false,...extra}));
  #|  let hovered = null,hoverTimer=0,pendingHover='';
  #|  const scrollQuietPeriod = 100;
  #|  let lastScroll = -Infinity;
  #|  let pointerX, pointerY;
  #|  let needsPointerMovement = false;
  #|  let pendingHoverOrigin = null;
  #|  let linkTimer=0;
  #|  let pendingMath=null;
  #|  const cancelLink=()=>clearTimeout(linkTimer);
  #|  const findLink=target=>{const link=target?.closest?.('a[data-block-link]');return link&&surface()?.contains(link)&&surface().getAttribute('aria-readonly')!=='true'?link:null;};
  #|  const linkData=link=>({block:link.closest('[data-block-id]')?.dataset.blockId||'',offset:Number(link.dataset.blockLink),target:link.getAttribute('href')});
  #|  const cancelHover=()=>{clearTimeout(hoverTimer);hoverTimer=0;pendingHover='';pendingHoverOrigin=null;};
  #|  abort.signal.addEventListener('abort',cancelHover,{once:true});
  #|  abort.signal.addEventListener('abort',cancelLink,{once:true});
  #|  const railOwner=document[Symbol.for('ourdocs.rail-owner.v1')] ||= {id:'',rect:null};
  #|  const claimRail=()=>{if(railOwner.id!==id){if(railOwner.element?.isConnected&&railOwner.visible){const rect=railOwner.element.getBoundingClientRect();railOwner.rect={left:rect.left,top:rect.top,width:rect.width,height:rect.height};}railOwner.id=id;for(const rail of document.querySelectorAll('[data-block-rail]'))if(rail.closest('[data-editor-chrome]')?.dataset.editorChrome!==id)rail.style.visibility='hidden';document.dispatchEvent(new CustomEvent('ourdocs-rail-owner',{detail:id}));}};
  #|  document.addEventListener('ourdocs-rail-owner',event=>{if(event.detail!==id){cancelHover();hovered=null;emit('rail-lost');}},options);
  #|  window.addEventListener('scroll', event => {
  #|    const owner = surface(), target = event.target;
  #|    if (!owner || !(target === document || target instanceof Element && target.contains(owner))) return;
  #|    lastScroll = performance.now();
  #|    const rail = root()?.querySelector('[data-block-rail]');
  #|    const hoverRail = rail && rail.dataset.hoverPinned !== 'true' ? rail : null;
  #|    hoverRail?.setAttribute('data-scroll-retiring', '');
  #|    const wasHovering = hovered || pendingHover || hoverRail?.dataset.presence === 'shown';
  #|    // A pointer move can hit the scrolled surface before the scroll event arrives.
  #|    const origin = pendingHoverOrigin && owner.getBoundingClientRect();
  #|    const movedAfterScroll = origin && origin.x === pendingHoverOrigin.x && origin.y === pendingHoverOrigin.y;
  #|    if (!movedAfterScroll) {
  #|      needsPointerMovement = true;
  #|      cancelHover();
  #|      hovered = null;
  #|    }
  #|    if (wasHovering) emit('unhover');
  #|  }, {...options, capture:true, passive:true});
  #|  // Commit the latest pointer destination, rather than chasing every row
  #|  // crossed in a fast sweep. Existing presence spans inter-block gaps.
  #|  const hoverBlock=(block,immediate=false,origin=null)=>{
  #|    const remaining = lastScroll + scrollQuietPeriod - performance.now();
  #|    const commit = () => {
  #|      cancelHover();
  #|      root()?.querySelector('[data-scroll-retiring]')?.removeAttribute('data-scroll-retiring');
  #|      claimRail();
  #|      emit('hover', {block});
  #|    };
  #|    if (immediate && remaining <= 0) { commit(); return; }
  #|    if(pendingHover===block){if(origin)pendingHoverOrigin=origin;return;}
  #|    cancelHover();pendingHover=block;
  #|    pendingHoverOrigin = origin;
  #|    const reveal = () => {
  #|      const quietIn = lastScroll + scrollQuietPeriod - performance.now();
  #|      if (quietIn > 0) { hoverTimer = setTimeout(reveal, quietIn); return; }
  #|      if (hoverAllowed()) commit();
  #|      else cancelHover();
  #|    };
  #|    hoverTimer = setTimeout(reveal, Math.max(50, remaining));
  #|  };
  #|  const isSelectionHandle = target => target.matches?.('[data-selection-handle]') && target.parentElement === surface()?.parentElement;
  #|  const inside = target => surface()?.contains(target) || root()?.contains(target) || isSelectionHandle(target);
  #|  const keys = event => {
  #|    if(event.target.closest?.(".blocks-code-controls,[data-code-resize],.blocks-todo-control,.blocks-todo-due,[data-heading-toggle]"))return;
  #|    const menu = root()?.querySelector('[data-command-menu]');
  #|    const input=document[Symbol.for('ourdocs.blocks.input.v1')];
  #|    if (event.isComposing || event.keyCode===229 || input?.entries.get(id)?.state.composing || input?.composing && input?.owner?.id===id) return;
  #|    const colorDialog=document.querySelector('[data-editor-ui="'+id+'"] [data-color-dialog]');
  #|    const owner = inside(event.target)||colorDialog?.contains(event.target);
  #|    if (!owner) return;
  #|    if (event.key === 'Tab' && !event.shiftKey && !event.altKey && !event.ctrlKey && !event.metaKey && event.target === surface()) {
  #|      const choice = root()?.querySelector('[data-paste-choice]');
  #|      const entry = input?.entries.get(id);
  #|      const { anchor, focus } = entry?.state || {};
  #|      const start = Math.min(anchor, focus), end = Math.max(anchor, focus);
  #|      const selected = Number.isInteger(anchor) && Number.isInteger(focus)
  #|        ? entry.state.leaves.filter(leaf => start === end
  #|            ? focus >= leaf.start && focus <= leaf.start + leaf.text.length
  #|            : leaf.start < end && leaf.start + leaf.text.length >= start)
  #|        : [];
  #|      const focusedLeaf = entry?.state.leaves.find(leaf => focus >= leaf.start && focus <= leaf.start + leaf.text.length);
  #|      const editable = !entry?.state.readOnly;
  #|      const listCommand = editable && selected.length && selected.every(leaf => leaf.list);
  #|      const selectionInList = selected.some(leaf => leaf.list);
  #|      const codeCommand = editable && focusedLeaf?.code && !focusedLeaf.table_cell;
  #|      const tableCommand = editable && focusedLeaf?.table_cell;
  #|      if (!listCommand && !selectionInList && !codeCommand && !tableCommand && choice?.getClientRects().length && getComputedStyle(choice).visibility === 'visible') {
  #|        event.preventDefault();
  #|        event.stopImmediatePropagation();
  #|        choice.focus({ preventScroll: true });
  #|        return;
  #|      }
  #|    }
  #|    const picker = root()?.querySelector('[data-emoji-picker]');
  #|    if (picker && !event.altKey && !event.ctrlKey && !event.metaKey && !event.shiftKey) {
  #|      const button = event.target.closest?.('[data-emoji-value]');
  #|      const first = picker.querySelector('[data-emoji-value]');
  #|      const inEditor = picker.dataset.emojiPicker === 'inline' && event.target === surface();
  #|      if (inEditor && first && event.key === 'Enter') {
  #|        event.preventDefault(); event.stopImmediatePropagation();
  #|        emit('choose-emoji', {target:first.dataset.emojiValue});
  #|        return;
  #|      }
  #|      const direction = {ArrowLeft:[-1,0],ArrowRight:[1,0],ArrowUp:[0,-1],ArrowDown:[0,1]}[event.key];
  #|      if (direction && (inEditor && event.key === 'ArrowDown' || picker.contains(button))) {
  #|        const results = picker.querySelectorAll('[data-emoji-value]');
  #|        let next = first;
  #|        if (button) {
  #|          const [dx,dy] = direction, rect = button.getBoundingClientRect();
  #|          let distance = Infinity;
  #|          next = null;
  #|          for (const item of results) {
  #|            const box = item.getBoundingClientRect();
  #|            const x = box.left - rect.left, y = box.top - rect.top;
  #|            const forward = dx*x + dy*y, cross = Math.abs(dy*x + dx*y);
  #|            if (forward > 1 && cross < 1 && forward < distance) {
  #|              next = item; distance = forward;
  #|            }
  #|          }
  #|        }
  #|        if (next) {
  #|          event.preventDefault(); event.stopImmediatePropagation();
  #|          picker.querySelector('[data-emoji-value][tabindex="0"]')?.setAttribute('tabindex','-1');
  #|          next.tabIndex = 0; next.focus();
  #|          return;
  #|        }
  #|      }
  #|    }
  #|    if(colorDialog&&event.target.closest?.('[role=radio]')){
  #|      const radios=[...colorDialog.querySelectorAll('[role=radio]')],current=radios.indexOf(document.activeElement);
  #|      if(['ArrowLeft','ArrowRight','ArrowUp','ArrowDown','Home','End'].includes(event.key)){
  #|        event.preventDefault();event.stopImmediatePropagation();
  #|        const columns=Number(getComputedStyle(event.target.closest('[role=radiogroup]')).getPropertyValue('--editor-color-columns'))||8;
  #|        const base=Math.max(0,current),row=Math.floor(base/columns)*columns;
  #|        const next=event.key==='Home'?row:event.key==='End'?Math.min(row+columns-1,radios.length-1):event.key==='ArrowUp'?(base+radios.length-columns)%radios.length:event.key==='ArrowDown'?(base+columns)%radios.length:row+(base-row+(event.key==='ArrowLeft'?columns-1:1))%columns;
  #|        radios.forEach((radio,i)=>radio.tabIndex=i===next?0:-1);radios[next]?.focus();return;
  #|      }
  #|      if(event.key==='Enter'||event.key===' '){event.preventDefault();event.stopImmediatePropagation();radios[current]?.click();return;}
  #|    }
  #|    if (document.documentElement.classList.contains('editor-is-dragging'))return;
  #|    if ((event.metaKey || event.ctrlKey) && event.altKey && !event.shiftKey &&
  #|        event.code === 'KeyM' && surface()?.contains(event.target) && commentSelection(event.repeat)) {
  #|      event.preventDefault();
  #|      event.stopImmediatePropagation();
  #|      return;
  #|    }
  #|    if (surface()?.contains(event.target) && (event.key==='Backspace'||event.key==='Delete'||event.key.length===1)) emit('changed');
  #|    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'k') {
  #|      event.preventDefault(); event.stopImmediatePropagation();
  #|      const link=findLink(event.target);
  #|      if(link)emit('edit-focused-link',linkData(link));else emit('link');
  #|      return;
  #|    }
  #|    if ((surface()?.contains(event.target)||event.target.closest?.('.editor-rail-button')||menu?.contains(event.target))&&event.altKey&&event.shiftKey&&['ArrowUp','ArrowDown'].includes(event.key)){event.preventDefault();event.stopImmediatePropagation();emit(event.key==='ArrowUp'?'moveup':'movedown',{block:event.target.closest?.('[data-table-block-handle]')?.dataset.blockDrag||event.target.closest?.('[data-block-rail]')?.dataset.blockRail||menu?.dataset.menuTarget||''});return;}
  #|    if(menu)return;
  #|    if(event.key==='Escape'&&document.querySelector(`[data-table-selection="${id}"]`))return;
  #|    if(event.key==='Escape'&&(document.documentElement.classList.contains('editor-resizing-table')||document.documentElement.classList.contains('editor-filling-table')))return;
  #|    if (event.key === 'Escape') { event.preventDefault(); event.stopImmediatePropagation(); emit('escape'); return; }
  #|    if (!menu && surface()?.contains(event.target) && event.altKey && event.key === 'F10') { event.preventDefault(); event.stopImmediatePropagation(); emit('block'); }
  #|  };
  #|  document.addEventListener('keydown',keys,{...options,capture:true});
  #|  document.addEventListener('click',event=>{
  #|    const trigger=event.target.closest?.('[data-mobile-keyboard-toggle]');
  #|    if(trigger?.dataset.mobileKeyboardToggle!==id)return;
  #|    event.preventDefault();event.stopImmediatePropagation();
  #|    const entry=document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id);
  #|    if(!entry)return;
  #|    document[Symbol.for('ourdocs.blocks.input.v1')].toggleKeyboard(id);
  #|    emit('keyboard',{after:!!entry.keyboardEnabled});
  #|  },{...options,capture:true});
  #|  document.addEventListener('mousedown',event=>{
  #|    if(event.target.closest?.('[data-mobile-keyboard-toolbar], [data-mobile-keyboard-toggle]'))event.preventDefault();
  #|  },options);
  #|  document.addEventListener('ourdocs-mobile-keyboard',event=>{
  #|    if(event.target?.dataset?.editorChrome===id)emit('keyboard',{after:!!event.detail});
  #|  },options);
  #|  document.addEventListener('click',event=>{
  #|    const formula=event.target.closest?.('[data-inline-math]')||pendingMath;
  #|    pendingMath=null;
  #|    if(formula&&surface()?.contains(formula)&&surface().getAttribute('aria-readonly')!=='true'){
  #|      const block=formula.closest('[data-block-id]');
  #|      emit('edit-inline-math',{block:block?.dataset.blockId||'',offset:Number(formula.dataset.mathStart),end:Number(formula.dataset.mathEnd)});
  #|      return;
  #|    }
  #|    const tableHandle=event.target.closest?.('[data-table-block-handle]');
  #|    if(tableHandle?.dataset.editorOwner===id){emit('table-block-actions',{block:tableHandle.dataset.blockDrag});return;}
  #|    const badge=event.target.closest?.('button[data-todo-due]');
  #|    if(badge&&surface()?.contains(badge))emit('todo-due',{block:badge.dataset.todoDue});
  #|  },options);
  #|  document.addEventListener('ourdocs-link-reveal',event=>{const link=findLink(event.target);if(link)emit('link-preview',linkData(link));},options);
  #|  document.addEventListener('ourdocs-mouse-selection-start', event => {
  #|    if (event.target === surface()) mouseSelectionStarted();
  #|  }, options);
  #|  document.addEventListener('ourdocs-mouse-selection-end', event => {
  #|    if (event.target === surface()) mouseSelectionFinished();
  #|  }, options);
  #|  document.addEventListener('ourdocs-touch-tap', event => {
  #|    if (event.target !== surface()) return;
  #|    cancelLink();
  #|    claimRail();
  #|    emit('surfaceclick');
  #|  }, options);
  #|  document.addEventListener('pointerover',event=>{
  #|    if(event.buttons || event.pointerType==='touch')return;
  #|    const link=findLink(event.target),old=findLink(event.relatedTarget),preview=root()?.querySelector('[data-link-preview]');
  #|    if(link&&link===old)return;
  #|    cancelLink();
  #|    if(link){linkTimer=setTimeout(()=>{if(link.isConnected)emit('link-preview',linkData(link));},100);return;}
  #|    if(preview&&!preview.contains(event.target)&&!preview.contains(document.activeElement))linkTimer=setTimeout(()=>emit('link-leave'),180);
  #|  },options);
  #|  document.addEventListener('pointerdown',event=>{
  #|    const formula=event.target.closest?.('[data-inline-math]');
  #|    pendingMath=formula&&surface()?.contains(formula)&&surface().getAttribute('aria-readonly')!=='true'?formula:null;
  #|    if (isSelectionHandle(event.target) || event.pointerType === 'touch' && surface()?.contains(event.target)) return;
  #|    cancelLink();
  #|    const chrome = root();
  #|    if (event.target.matches?.('[data-editor-sheet]') && chrome?.contains(event.target)) {
  #|      const { left, top, right, bottom } = event.target.getBoundingClientRect();
  #|      if (event.clientX < left || event.clientX > right || event.clientY < top || event.clientY > bottom) {
  #|        emit('outside');
  #|        return;
  #|      }
  #|    }
  #|    if (chrome?.contains(event.target)||event.target.closest?.('[data-table-block-handle]')?.dataset.editorOwner===id) {
  #|      // Keep mouse focus in the editor without canceling WebKit's touch click.
  #|      if (event.target.closest('[data-mobile-keyboard-toolbar], [data-mobile-keyboard-toggle]')) event.preventDefault();
  #|      else if (event.pointerType==='mouse' && event.target.closest('button') && !event.target.closest('[data-link-dialog]')) event.preventDefault();
  #|      return;
  #|    }
  #|    if (surface()?.contains(event.target)){claimRail();emit('surfaceclick');}
  #|    else emit('outside');
  #|  },{...options,capture:true});
  #|  document.addEventListener('pointermove',event=>{
  #|    if(!hoverAllowed()){cancelHover();return;}
  #|    const moved = event.clientX !== pointerX || event.clientY !== pointerY;
  #|    pointerX = event.clientX;
  #|    pointerY = event.clientY;
  #|    if (needsPointerMovement && !moved) return;
  #|    needsPointerMovement = false;
  #|    // Browser hit testing wins over the decoration behind a floating handle.
  #|    const rail=event.target.closest?.('[data-block-rail]');if(rail&&root()?.contains(rail)){hoverBlock(rail.dataset.blockRail,true);return;}
  #|    // The gutter only retains the current visible handle; it cannot reveal one.
  #|    const current=root()?.querySelector('[data-block-rail][data-presence="shown"]'),button=current?.querySelector('.editor-rail-button');
  #|    if(button){
  #|      const box=button.getBoundingClientRect(),css=getComputedStyle(current),scale=box.width/(parseFloat(getComputedStyle(button).width)||box.width);
  #|      const gap=(parseFloat(css.getPropertyValue('--editor-rail-hover-gap'))||6)*scale,x=event.clientX;
  #|      const bridge=current.hasAttribute('data-trailing-rail')?x>=box.left-gap&&x<box.left:x>=box.right&&x<box.right+gap;
  #|      if(css.visibility!=='hidden'&&railOwner.id===id&&bridge&&event.clientY>=box.top&&event.clientY<=box.bottom){cancelHover();return;}
  #|    }
  #|    // Native markers belong to their list item even though the marker lives
  #|    // outside its text element and may hit-test as the enclosing list.
  #|    const marker=[...(surface()?.querySelectorAll('li > [data-block-id]')||[])].reverse().find(block=>{const rect=block.getBoundingClientRect(),list=block.parentElement.parentElement,gutter=parseFloat(getComputedStyle(list).paddingInlineStart)||0;return event.clientX>=rect.left-gutter&&event.clientX<rect.left&&event.clientY>=rect.top&&event.clientY<=rect.bottom;});
  #|    // Quotes and table chrome publish the same DOM-owned container region.
  #|    const region=event.target.closest?.('[data-block-hover-zone]');
  #|    const code=event.target.closest?.('.blocks-code-container')?.querySelector('.blocks-code-block[data-block-id]');
  #|    let element = region?.closest('[data-block-container]')||marker||code||event.target.closest?.('[data-block-id]')||(event.target.matches?.('[data-quote-id]')?event.target:null);
  #|    const cell=event.target.closest?.('[data-table-cell]');
  #|    if(!element&&cell){const leaves=[...cell.querySelectorAll('[data-block-id]')].filter(leaf=>{const rect=leaf.getBoundingClientRect();return leaf.closest('[data-table-cell]')===cell&&event.clientX>=rect.left&&event.clientX<=rect.right;});element=leaves.reduce((nearest,leaf)=>{const distance=el=>{const rect=el.getBoundingClientRect();return Math.max(rect.top-event.clientY,0,event.clientY-rect.bottom);};return !nearest||distance(leaf)<distance(nearest)?leaf:nearest;},null);}
  #|    if (element && surface()?.contains(element)) {
  #|      const rect = (element.closest('.blocks-code-container') || element).getBoundingClientRect();
  #|      hovered={left:rect.left,top:rect.top,bottom:rect.bottom};
  #|      hoverBlock(element.dataset.blockId||element.dataset.quoteId||element.dataset.tableId, false,
  #|        moved ? surface().getBoundingClientRect() : null);
  #|    } else if(event.target.closest?.('[data-table-id]')){cancelHover();hovered=null;emit('unhover');
  #|    } else if (!root()?.contains(event.target) && !(hovered && event.clientX>=Math.min(hovered.left-64,root()?.querySelector('[data-block-rail]')?.getBoundingClientRect().left??hovered.left-64) && event.clientX<=hovered.left && event.clientY>=hovered.top && event.clientY<=hovered.bottom)) {
  #|      const owner=surface(),blocks=[...(owner?.querySelectorAll('[data-block-id]')||[])],first=blocks[0]?.getBoundingClientRect(),last=blocks.at(-1)?.getBoundingClientRect(),box=owner?.getBoundingClientRect();
  #|      const between=owner?.contains(event.target)&&first&&last&&event.clientY>=first.top&&event.clientY<=last.bottom&&event.clientX>=box.left&&event.clientX<=box.right;
  #|      cancelHover();if(!between){hovered=null;emit('unhover');}
  #|    }
  #|  },options);
  #|  document.addEventListener('focusin',event=>{
  #|    cancelLink();
  #|    if(inside(event.target)){
  #|      claimRail();emit('rail-focus');
  #|      const link=findLink(event.target);if(link)emit('link-preview',linkData(link));
  #|    }else emit('outside');
  #|  },options);
  #|  return {abort,id};
  #|}

///|
extern "js" fn detach_chrome(bridge : ChromeBridge) -> Unit =
  #|(bridge) => {bridge.abort.abort();const surface=document.getElementById(bridge.id);surface?.removeAttribute("aria-controls");surface?.removeAttribute("aria-activedescendant");surface?.removeAttribute("aria-expanded");}

///|
extern "js" fn chrome_owns_focus(id : String) -> Bool =
  #|(id) => { const root=document.querySelector(`[data-editor-chrome="${id}"]`); return !!root?.contains(document.activeElement); }

///|
extern "js" fn focus_inline_input(id : String) -> Unit =
  #|(id) => {
  #| const input = document.querySelector(`[data-editor-chrome="${id}"] [data-inline-focus="true"]`);
  #| input?.focus({preventScroll:true});
  #| if (input?.type === 'text') input.select();
  #|}

///|
extern "js" fn focus_colors(id : String) -> Unit =
  #|(id) => { const dialog=document.querySelector(`[data-editor-chrome="${id}"] [data-color-dialog]`); (dialog?.querySelector('[aria-checked="true"]')||dialog?.querySelector('button'))?.focus({preventScroll:true}); }

///|
extern "js" fn focus_selection_more(id : String) -> Unit =
  #|id=>document.querySelector('[data-editor-chrome="'+id+'"] [data-selection-action="more"]')?.focus({preventScroll:true})

///|
extern "js" fn place_surface(id : String) -> Unit =
  #|(id) => {
  #|  const root=document.querySelector(`[data-editor-chrome="${id}"]`);
  #|  const state=document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.state;
  #|  const owner=document.getElementById(id);
  #|  document[Symbol.for('ourdocs.chrome.position.v1')]?.get(id)?.place();
  #|  if(!state || state.readOnly || state.composing){owner?.removeAttribute('aria-controls');owner?.removeAttribute('aria-expanded');owner?.removeAttribute('aria-activedescendant');return;}
  #|  document[Symbol.for('ourdocs.menu.v1')]?.get(`${id}-commands`)?.();
  #|}

///|
#derive(FromJson)
priv struct ChromeEvent {
  kind : String
  target : String
  after : Bool
  block : String
  offset : Int32?
  end : Int32?
  placement : String?
  section : Bool?
}

///|
extern "js" fn editor_focused(id : String) -> Bool =
  #|(id) => {const element=document.getElementById(id),manager=document[Symbol.for('ourdocs.blocks.input.v1')],entry=manager?.entries.get(id);return document.activeElement===element||!!entry&&!!manager?.context?.ownsFocus?.(element);}

///|
extern "js" fn is_selecting_with_mouse(id : String) -> Bool =
  #|id => !!document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.isSelectingWithMouse?.()

///|
extern "js" fn is_composing(id : String) -> Bool =
  #|(id) => { const entry=document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id);return !entry || entry.state.composing || entry.state.readOnly; }

///|
fn panel_attrs(kind : String) -> @html.Attrs {
  @html.Attrs::build().data_set("floating-panel", kind)
}

///|
extern "js" fn rail_is_owner(id : String) -> Bool =
  #|id=>document[Symbol.for('ourdocs.rail-owner.v1')]?.id===id

///|
#external
priv type OverlayViewport

///|
/// Measure the visible client area, excluding scrollbar gutters and borders.
extern "js" fn overlay_viewport() -> OverlayViewport =
  #| () => (pane) => {
  #|   const viewport = window.visualViewport;
  #|   let top = viewport?.offsetTop ?? 0;
  #|   let left = viewport?.offsetLeft ?? 0;
  #|   let bottom = viewport ? top + viewport.height : innerHeight;
  #|   let right = Math.min(document.documentElement.clientWidth, viewport ? left + viewport.width : innerWidth);
  #|   if (pane) {
  #|     const bounds = pane.getBoundingClientRect();
  #|     const paneTop = bounds.top + pane.clientTop, paneLeft = bounds.left + pane.clientLeft;
  #|     top = Math.max(top, paneTop);
  #|     left = Math.max(left, paneLeft);
  #|     bottom = Math.min(bottom, paneTop + pane.clientHeight);
  #|     right = Math.min(right, paneLeft + pane.clientWidth);
  #|   }
  #|   const vertical = (above, below, height, preferAbove) => {
  #|     const fits = y => y >= top + 8 && y + height <= bottom - 8;
  #|     const preferred = preferAbove ? above : below;
  #|     const alternate = preferAbove ? below : above;
  #|     // With no room on either side, preserve the anchor's preferred offset.
  #|     return !fits(preferred) && fits(alternate) ? alternate : preferred;
  #|   };
  #|   return { top, left, bottom, right, vertical };
  #| }
