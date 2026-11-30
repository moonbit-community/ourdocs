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
  #|(id, slot) => document.getElementById(id)?.querySelector('[data-comment-focus="' + slot + '"]')?.focus({ preventScroll: true })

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
  resize : (Bool) -> Unit,
  open_marker : (String) -> Unit,
  toggle_resolved : (Bool) -> Unit,
) -> () -> Unit =
  #|(id, editor, refresh, resize, openMarker, toggleResolved) => {
  #|  const abort = new AbortController();
  #|  const options = { signal: abort.signal };
  #|  const media = matchMedia('(max-width: 1050px)');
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
  #|  document.addEventListener('toggle', event => {
  #|    if (event.target instanceof HTMLDetailsElement && event.target.id === id + '-resolved') {
  #|      toggleResolved(event.target.open);
  #|    }
  #|  }, { ...options, capture: true });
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
    compact => @modal.set_open(id, true, modal=compact),
    thread => scheduler.add(emit(OpenComment(thread, CommentMarkerClick))),
    open => scheduler.add(emit(ResolvedCommentsToggled(open))),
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
