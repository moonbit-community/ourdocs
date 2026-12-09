///|
extern "js" fn comments_compact() -> Bool =
  #|() => matchMedia('(max-width: 1050px)').matches

///|
extern "js" fn compact_document_tools() -> Bool =
  #|() => matchMedia('(max-width: 520px)').matches

///|
extern "js" fn comments_visible() -> Bool =
  #|() => !document.hidden && navigator.onLine

///|
fn change_comments_dialog(
  id : String,
  open : Bool,
  compose~ : Bool = false,
  from_marker~ : Bool = false,
  opener~ : String = "",
  take_focus~ : Bool = true,
  restore~ : Bool = false,
) -> @rabbita.Cmd {
  if !open {
    return @modal.close(id)
  }
  @cmd.custom_cmd(
    _ => {
      let compact = comments_compact()
      @modal.set_open(
        id,
        true,
        modal=compact,
        opener=if take_focus && !compose && !from_marker {
          if opener.is_empty() {
            id + "-trigger"
          } else {
            opener
          }
        } else {
          ""
        },
        preserve_focus=from_marker || !take_focus,
        before_open=() => set_comments_dialog_restored(id, restore),
      )
      if take_focus && (!from_marker || compact) {
        focus_comments_slot(
          id,
          if compose {
            "input"
          } else if from_marker {
            "thread"
          } else {
            "title"
          },
        )
      }
    },
    kind=@cmd.after_render,
  )
}

///|
extern "js" fn set_comments_dialog_restored(
  id : String,
  restore : Bool,
) -> Unit =
  #|(id, restore) => document.getElementById(id)?.toggleAttribute('data-document-panel-restored', restore)

///|
fn focus_comment_heading(id : String, slot : String) -> @rabbita.Cmd {
  @cmd.custom_cmd(_ => focus_comments_slot(id, slot), kind=@cmd.after_render)
}

///|
extern "js" fn focus_comments_slot(id : String, slot : String) -> Unit =
  #|(id, slot) => {
  #|  const dialog = document.getElementById(id);
  #|  const scope = slot === 'input' || slot === 'new' ? dialog?.querySelector('.comment-new-card') : dialog;
  #|  const target = scope?.querySelector('[data-comment-focus="' + slot + '"]');
  #|  if (!target) return;
  #|  if (slot === 'input' || slot === 'new') {
  #|    const body = dialog.querySelector('.comments-body');
  #|    const card = target.closest('.comment-new-card');
  #|    const composer = target.closest('.comment-composer');
  #|    let reveal = slot === 'input' ? card : target;
  #|    if (reveal && reveal.getBoundingClientRect().height > body.clientHeight) reveal = composer ?? target;
  #|    if (reveal && reveal.getBoundingClientRect().height > body.clientHeight) {
  #|      reveal = composer?.querySelector('.comment-compose-actions') ?? reveal;
  #|    }
  #|    const frame = body.getBoundingClientRect();
  #|    const top = frame.top + body.clientTop, bottom = top + body.clientHeight;
  #|    const box = (reveal ?? target).getBoundingClientRect();
  #|    if (box.top < top) body.scrollTop += box.top - top - 8;
  #|    else if (box.bottom > bottom) body.scrollTop += box.bottom - bottom + 8;
  #|  }
  #|  target.focus({ preventScroll: true });
  #|}

///|
extern "js" fn click_selects_comment_text(event : @dom.MouseEvent) -> Bool =
  #|event => {
  #|  const row = event.currentTarget;
  #|  const selection = row.ownerDocument.getSelection();
  #|  return event.detail > 0 && !!selection?.rangeCount && !selection.isCollapsed &&
  #|    selection.getRangeAt(0).intersectsNode(row);
  #|}

///|
extern "js" fn comment_heading_key_target(event : @dom.KeyboardEvent) -> Bool =
  #|event => event.target === event.currentTarget

///|
extern "js" fn comment_pointer_in_card(event : @dom.FocusEvent) -> Bool =
  #|event => {
  #|  return event.target.closest('.comments-dialog')?.hasAttribute('data-comment-pointer') ?? false;
  #|}

///|
extern "js" fn after_comment_pointer_end(
  event : @dom.FocusEvent,
  callback : () -> Unit,
) -> Unit =
  #|(event, callback) => {
  #|  const input = event.target;
  #|  const pointer = input.closest('.comments-dialog')?.dataset.commentPointer;
  #|  const controller = new AbortController();
  #|  const finish = event => {
  #|    if (event && String(event.pointerId) !== pointer) return;
  #|    controller.abort();
  #|    // Let the click activate its card before closing the old composer.
  #|    requestAnimationFrame(() => {
  #|      if (document.activeElement !== input) callback();
  #|    });
  #|  };
  #|  if (pointer === undefined) return finish();
  #|  const options = { capture: true, signal: controller.signal };
  #|  document.addEventListener('pointerup', finish, options);
  #|  document.addEventListener('pointercancel', finish, options);
  #|}

///|
fn reveal_comment_card(
  dialog : String,
  id : String,
  focus~ : Bool = false,
  slot~ : String = "thread",
) -> @rabbita.Cmd {
  @cmd.custom_cmd(
    _ => scroll_comment_card(dialog, id, focus, slot),
    kind=@cmd.after_render,
  )
}

///|
extern "js" fn scroll_comment_card(
  dialog : String,
  id : String,
  focus : Bool,
  slot : String,
) -> Unit =
  #|(dialog, id, focus, slot) => {
  #|  const panel = document.getElementById(dialog);
  #|  const body = panel?.querySelector('.comments-body');
  #|  const card = body?.querySelector('[data-comment-thread="' + CSS.escape(id) + '"]');
  #|  if (!panel?.open || !card) return;
  #|  const target = card.querySelector('[data-comment-focus="' + slot + '"]') ?? card;
  #|  const frame = body.getBoundingClientRect(), box = target.getBoundingClientRect();
  #|  if (box.top < frame.top) body.scrollTop += box.top - frame.top - 8;
  #|  else if (box.bottom > frame.bottom) body.scrollTop += box.bottom - frame.bottom + 8;
  #|  if (focus) target.focus({ preventScroll: true });
  #|}

///|
fn follow_visible_comments(dialog : String) -> @rabbita.Cmd {
  @cmd.custom_cmd(_ => reset_comments_position(dialog), kind=@cmd.after_render)
}

///|
extern "js" fn reset_comments_position(dialog : String) -> Unit =
  #|dialog => {
  #|  const body = document.getElementById(dialog)?.querySelector('.comments-body');
  #|  if (!body) return;
  #|  requestAnimationFrame(() => {
  #|    const expanded = [...body.querySelectorAll('.comment-card[data-comment-in-view="true"]')]
  #|      .filter(card => card.querySelector('.comment-row[aria-expanded="true"]'));
  #|    if (!expanded.length) return;
  #|    const pending = expanded
  #|      .flatMap(card => [...card.querySelectorAll('.comment-card-expansion')])
  #|      .flatMap(element => element.getAnimations())
  #|      .filter(animation => animation.playState === 'running');
  #|    const align = () => {
  #|      if (!body.isConnected) return;
  #|      const cards = [...body.querySelectorAll('.comment-card[data-comment-in-view="true"]')]
  #|        .filter(card => card.querySelector('.comment-row[aria-expanded="true"]'));
  #|      if (!cards.length) return;
  #|      const frame = body.getBoundingClientRect();
  #|      const top = frame.top + body.clientTop, bottom = top + body.clientHeight;
  #|      const boxes = cards.map(card => card.getBoundingClientRect());
  #|      const frameHeight = bottom - top, viewCenter = (top + bottom) / 2;
  #|      const activeIndex = cards.findIndex(card => card.dataset.commentActive === 'true');
  #|      let first = 0, last = boxes.length - 1;
  #|      let groupTop = boxes[first].top, groupBottom = boxes[last].bottom;
  #|      if (groupBottom - groupTop > frameHeight - 16) {
  #|        let bestCount = 0, bestDistance = Infinity, bestFirst = -1, bestLast = -1;
  #|        for (let start = 0; start < boxes.length; start++) {
  #|          for (let end = start; end < boxes.length; end++) {
  #|            if (boxes[end].bottom - boxes[start].top > frameHeight - 16) break;
  #|            if (activeIndex >= 0 && (activeIndex < start || activeIndex > end)) continue;
  #|            const count = end - start + 1;
  #|            const center = (boxes[start].top + boxes[end].bottom) / 2;
  #|            const distance = Math.abs(center - viewCenter);
  #|            if (count > bestCount || (count === bestCount && distance < bestDistance)) {
  #|              bestCount = count;
  #|              bestDistance = distance;
  #|              bestFirst = start;
  #|              bestLast = end;
  #|            }
  #|          }
  #|        }
  #|        if (bestFirst >= 0) {
  #|          first = bestFirst;
  #|          last = bestLast;
  #|        } else if (activeIndex >= 0) {
  #|          first = activeIndex;
  #|          last = activeIndex;
  #|        } else {
  #|          const nearest = boxes.reduce((best, box, index) => {
  #|            const distance = Math.abs((box.top + box.bottom) / 2 - viewCenter);
  #|            return distance < best.distance ? { index, distance } : best;
  #|          }, { index: 0, distance: Infinity }).index;
  #|          first = nearest;
  #|          last = nearest;
  #|        }
  #|        groupTop = boxes[first].top;
  #|        groupBottom = boxes[last].bottom;
  #|      }
  #|      const groupHeight = groupBottom - groupTop;
  #|      let delta = 0;
  #|      if (groupHeight > frameHeight) delta = (groupTop + groupBottom - top - bottom) / 2;
  #|      else if (groupTop < top + 8) delta = groupTop - top - 8;
  #|      else if (groupBottom > bottom - 8) delta = groupBottom - bottom + 8;
  #|      if (delta) body.scrollTop += delta;
  #|    };
  #|    if (pending.length) Promise.allSettled(pending.map(animation => animation.finished))
  #|      .then(() => requestAnimationFrame(align));
  #|    else align();
  #|  });
  #|}

///|
extern "js" fn paint_comment_range(
  editor : String,
  block : String,
  start : Int32,
  end : Int32,
  text : String,
  jump : Int32,
) -> Unit =
  #|(id, block, start, end, text, jump) => {
  #|  const sheet = document.getElementById(id + '-comments');
  #|  const covered = sheet?.matches(':modal') ? sheet.offsetHeight : 0;
  #|  document[Symbol.for('ourdocs.blocks.input.v1')]?.annotate(id, block, start, end, text, jump, covered);
  #|}

///|
extern "js" fn paint_comment_markers(editor : String, markers : String) -> Unit =
  #|(id, markers) => document[Symbol.for('ourdocs.blocks.input.v1')]?.annotateMarkers(id, markers)

///|
extern "js" fn watch_comments(
  id : String,
  editor : String,
  refresh : () -> Unit,
  resize : (Bool) -> Unit,
  open_marker : (String) -> Unit,
  visible_changed : (FixedArray[String], Bool) -> Unit,
) -> () -> Unit =
  #|(id, editor, refresh, resize, openMarker, visibleChanged) => {
  #|  const abort = new AbortController();
  #|  const options = { signal: abort.signal };
  #|  const media = matchMedia('(max-width: 1050px)');
  #|  let frame = 0, last = '', surface, dialog;
  #|  let wasShowing = false, scrolled = false;
  #|  const size = new ResizeObserver(() => schedule());
  #|  const panel = new MutationObserver(() => schedule());
  #|  const mounts = new MutationObserver(() => schedule());
  #|  function schedule() {
  #|    if (!frame) frame = requestAnimationFrame(measure);
  #|  }
  #|  function measure() {
  #|    frame = 0;
  #|    if (!surface || !dialog) {
  #|      surface = document.getElementById(editor);
  #|      dialog = document.getElementById(id);
  #|      const viewport = surface?.closest('[data-editor-scrollport]');
  #|      if (!viewport || !dialog) { surface = null; return; }
  #|      mounts.disconnect();
  #|      size.observe(viewport);
  #|      size.observe(surface);
  #|      size.observe(dialog);
  #|      panel.observe(dialog, { attributes: true, attributeFilter: ['open', 'data-document-outline', 'data-show-comments'] });
  #|    }
  #|    const showing = dialog.open && dialog.dataset.showComments === 'true';
  #|    const animate = wasShowing && showing && scrolled;
  #|    wasShowing = showing;
  #|    scrolled = false;
  #|    const ids = showing
  #|      ? document[Symbol.for('ourdocs.blocks.input.v1')]?.visibleAnnotations(editor, dialog.matches(':modal') ? dialog.offsetHeight : 0) ?? []
  #|      : [];
  #|    const key = ids.join(',');
  #|    if (key !== last) {
  #|      last = key;
  #|      visibleChanged(ids, animate);
  #|    }
  #|  }
  #|  document.addEventListener('scroll', event => {
  #|    if (event.target instanceof Element && (surface?.contains(event.target) || event.target.contains(surface))) {
  #|      scrolled = true;
  #|      schedule();
  #|    }
  #|  }, { ...options, capture: true, passive: true });
  #|  document.addEventListener('ourdocs-annotation-markers', event => {
  #|    if (event.target.id === editor) schedule();
  #|  }, options);
  #|  mounts.observe(document.getElementById('app'), { childList: true, subtree: true });
  #|  schedule();
  #|  const syncMode = () => {
  #|    const dialog = document.getElementById(id);
  #|    const compact = media.matches;
  #|    if (!dialog?.open || dialog.matches(':modal') === compact) return;
  #|    // Preserve an active modal when the background sidebar changes layout.
  #|    if (compact && document.querySelector('dialog:modal')) return;
  #|    resize(compact);
  #|    refresh();
  #|  };
  #|  media.addEventListener('change', syncMode, options);
  #|  document.addEventListener('close', event => {
  #|    if (event.target instanceof HTMLDialogElement && event.target.id !== id) syncMode();
  #|  }, { ...options, capture: true });
  #|  document.addEventListener('ourdocs-annotation-open', event => {
  #|    if (event.target.id === editor) openMarker(event.detail);
  #|  }, options);
  #|  document.addEventListener('pointerdown', event => {
  #|    if (!event.isPrimary || !(event.target instanceof Element)) return;
  #|    const card = event.target.closest('.comment-card[data-comment-thread]');
  #|    const panel = card?.closest('.comments-dialog');
  #|    if (panel?.id === id) panel.dataset.commentPointer = String(event.pointerId);
  #|  }, { ...options, capture: true });
  #|  const clearCommentPointer = event => {
  #|    const panel = document.getElementById(id);
  #|    if (panel?.dataset.commentPointer === String(event.pointerId)) delete panel.dataset.commentPointer;
  #|  };
  #|  document.addEventListener('pointerup', clearCommentPointer, options);
  #|  document.addEventListener('pointercancel', clearCommentPointer, options);
  #|  window.addEventListener('online', refresh, options);
  #|  document.addEventListener('visibilitychange', () => { if (!document.hidden) refresh(); }, options);
  #|  return () => {
  #|    abort.abort();
  #|    cancelAnimationFrame(frame);
  #|    mounts.disconnect();
  #|    panel.disconnect();
  #|    size.disconnect();
  #|  };
  #|}

///|
suberror CommentsBinding {
  CommentsBinding(String, String, @rabbita.Emit[CommentMsg])
}

///|
fn load_comments_binding(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is CommentsBinding(id, editor, emit) else { return None }
  let mut emit = emit
  let stop = watch_comments(
    id,
    editor,
    () => scheduler.add(emit(RefreshComments)),
    compact => @modal.set_open(id, true, modal=compact),
    thread => scheduler.add(emit(OpenComment(thread, CommentMarkerClick))),
    (ids, animate) => {
      scheduler.add(
        emit(VisibleCommentsChanged(ids.iter().to_array(), animate)),
      )
    },
  )
  Some({
    unload: _ => stop(),
    update_tagger: payload => {
      if payload is CommentsBinding(_, _, next) {
        emit = next
      }
    },
  })
}

///|
suberror CommentSignal {
  CommentSignal(@rabbita.Cmd)
}

///|
fn load_comment_signal(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is CommentSignal(command) else { return None }
  scheduler.add(command)
  Some({ unload: _ => (), update_tagger: _ => (), })
}

///|
fn comment_signal(
  key : String,
  msg : CommentMsg,
  emit : @rabbita.Emit[CommentMsg],
) -> @sub.Sub {
  @sub.custom_sub(
    key,
    Local,
    CommentSignal(emit(msg)),
    @sub.SubLoader(load_comment_signal),
  )
}
