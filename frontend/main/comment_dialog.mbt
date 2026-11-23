///|
extern "js" fn comments_compact() -> Bool =
  #|() => matchMedia('(max-width: 1050px)').matches

///|
extern "js" fn comments_visible() -> Bool =
  #|() => !document.hidden && navigator.onLine

///|
extern "js" fn set_comments_dialog(
  id : String,
  open : Bool,
  slot : String,
) -> Unit =
  #|(id, open, slot) => {
  #|  const dialog = document.getElementById(id);
  #|  if (!dialog) return;
  #|  if (!open) {
  #|    if (dialog.open) dialog.close();
  #|    return;
  #|  }
  #|  const compact = matchMedia('(max-width: 1050px)').matches;
  #|  const fromMarker = slot === 'marker';
  #|  if (fromMarker && !compact) {
  #|    if (!dialog.open) {
  #|      const editor = document.activeElement;
  #|      dialog.show();
  #|      editor?.focus({ preventScroll: true });
  #|    }
  #|    return;
  #|  }
  #|  if (!dialog.open) {
  #|    if (slot === 'title') document.getElementById(id + '-trigger')?.focus({ preventScroll: true });
  #|    if (compact) dialog.showModal();
  #|    else dialog.show();
  #|  }
  #|  dialog.querySelector('[data-comment-focus="' + (fromMarker ? 'thread' : slot) + '"]')?.focus({ preventScroll: true });
  #|}

///|
fn change_comments_dialog(
  id : String,
  open : Bool,
  compose~ : Bool = false,
  from_marker~ : Bool = false,
) -> @rabbita.Cmd {
  @cmd.custom_cmd(
    _ => {
      set_comments_dialog(
        id,
        open,
        if compose {
          "input"
        } else if from_marker {
          "marker"
        } else {
          "title"
        },
      )
    },
    kind=@cmd.after_render,
  )
}

///|
fn focus_comment_heading(id : String, slot : String) -> @rabbita.Cmd {
  @cmd.custom_cmd(_ => focus_comments_slot(id, slot), kind=@cmd.after_render)
}

///|
extern "js" fn focus_comments_slot(id : String, slot : String) -> Unit =
  #|(id, slot) => document.getElementById(id)?.querySelector('[data-comment-focus="' + slot + '"]')?.focus({ preventScroll: true })

///|
extern "js" fn comments_did_close(id : String) -> Bool =
  #|(id) => {
  #|  const dialog = document.getElementById(id);
  #|  if (!dialog || dialog.open) return false;
  #|  if (document.activeElement === document.body || dialog.contains(document.activeElement)) {
  #|    document.getElementById(id + '-trigger')?.focus({ preventScroll: true });
  #|  }
  #|  return true;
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
  #|(id, block, start, end, text, jump) => document[Symbol.for('ourdocs.blocks.input.v1')]?.annotate(id, block, start, end, text, jump)

///|
extern "js" fn paint_comment_markers(editor : String, markers : String) -> Unit =
  #|(id, markers) => document[Symbol.for('ourdocs.blocks.input.v1')]?.annotateMarkers(id, markers)

///|
extern "js" fn watch_comments(
  id : String,
  editor : String,
  refresh : () -> Unit,
  open_marker : (String) -> Unit,
) -> () -> Unit =
  #|(id, editor, refresh, openMarker) => {
  #|  const abort = new AbortController();
  #|  const options = { signal: abort.signal };
  #|  const media = matchMedia('(max-width: 1050px)');
  #|  media.addEventListener('change', () => {
  #|    const dialog = document.getElementById(id);
  #|    if (!dialog?.open) return;
  #|    const focus = dialog.contains(document.activeElement) ? document.activeElement : null;
  #|    dialog.close();
  #|    if (media.matches) dialog.showModal();
  #|    else dialog.show();
  #|    focus?.focus({ preventScroll: true });
  #|    refresh();
  #|  }, options);
  #|  document.addEventListener('ourdocs-annotation-open', event => {
  #|    if (event.target.id === editor) openMarker(event.detail);
  #|  }, options);
  #|  window.addEventListener('online', refresh, options);
  #|  document.addEventListener('visibilitychange', () => { if (!document.hidden) refresh(); }, options);
  #|  return () => abort.abort();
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
    thread => scheduler.add(emit(OpenComment(thread, CommentMarkerClick))),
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
