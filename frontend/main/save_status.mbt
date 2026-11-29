///|
#derive(Eq)
struct SaveStatus {
  kind : String
  label : String
  detail : String
  icon : String
}

///|
/// One status represents connection, server acknowledgments and the title draft.
fn document_save_status(
  live : LiveView,
  composing : Bool,
  title : TitleModel,
) -> SaveStatus {
  if !live.error.is_empty() {
    return {
      kind: "error",
      label: "save.statusError",
      detail: live.error,
      icon: "alert",
    }
  }
  let title_pending = title.pending()
  if title_pending && !title.error.is_empty() {
    return {
      kind: "error",
      label: "save.titleAttention",
      detail: if title.error == "title.conflict" {
        "save.titleConflictHint"
      } else {
        title.error
      },
      icon: "alert",
    }
  }
  if live.connection == "offline" {
    return {
      kind: "offline",
      label: if live.dirty && live.local_status == "saved" {
        "save.offlineLocal"
      } else {
        "sync.offline"
      },
      detail: "save.offlineHint",
      icon: "cloud-off",
    }
  }
  if live.connection == "connecting" || live.connection == "syncing" {
    return {
      kind: "connecting",
      label: "sync." + live.connection,
      detail: "save.note",
      icon: "sync",
    }
  }
  if live.editing || composing {
    return {
      kind: "editing",
      label: "save.editing",
      detail: "save.note",
      icon: "pencil",
    }
  }
  if live.busy || title.busy {
    return {
      kind: "saving",
      label: "save.saving",
      detail: "save.note",
      icon: "sync",
    }
  }
  if live.dirty || title.composing || title_pending {
    return {
      kind: "unsaved",
      label: "save.unsaved",
      detail: "save.note",
      icon: "cloud",
    }
  }
  { kind: "saved", label: "save.saved", detail: "save.note", icon: "check", }
}

///|
priv suberror SaveShortcutBinding {
  SaveShortcutBinding(@rabbita.Emit[Unit])
}

///|
fn load_save_shortcut(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is SaveShortcutBinding(emit) else { return None }
  let mut tagger = emit
  let stop = listen_save_shortcut(() => scheduler.add(tagger(())))
  Some({
    unload: _ => stop(),
    update_tagger: payload => {
      if payload is SaveShortcutBinding(next) {
        tagger = next
      }
    },
  })
}

///|
fn save_shortcut_component(
  status : @rabbita.Val[SaveStatus],
  language : @rabbita.Val[String],
  id : String,
) -> @rabbita.Val[@html.Html] {
  let input = status.map2(language, (status, language) => (status, language))
  let (state, _) = @rabbita.create_state_with_input(
    input~,
    init=(_, _) => (false, @rabbita.none),
    update=(state, input, _ : Unit, _) => {
      let (status, language) = input
      let message = if status.kind == "error" {
        @i18n.text(language, status.detail)
      } else {
        @i18n.text(
          language,
          match status.kind {
            "saved" => "save.toastSaved"
            "offline" => "save.offlineHint"
            "unsaved" | "editing" => "save.toastPending"
            _ => "save.toastSaving"
          },
        )
      }
      (
        state,
        @cmd.batch([
          @cmd.custom_cmd(_ => save_for_shell_update()),
          @toast.show(
            "document-save:" + id,
            message,
            tone=if status.kind == "error" {
              Error
            } else if status.kind == "saved" {
              Success
            } else {
              Info
            },
          ),
        ]),
      )
    },
    subscriptions=(_, _, emit) => {
      @sub.custom_sub(
        "document-save-shortcut",
        Local,
        SaveShortcutBinding(emit),
        @sub.SubLoader(load_save_shortcut),
      )
    },
  )
  state.view(_ => nothing)
}

///|
priv suberror SaveFailureBinding {
  SaveFailureBinding(String, String, String, @rabbita.Cmd?)
}

///|
fn load_save_failure(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is SaveFailureBinding(id, message, label, retry) else {
    return None
  }
  scheduler.add(@toast.show(id, message, tone=Error, duration=0, action=label))
  let stop = match retry {
    Some(retry) => @toast.listen_action(id, () => scheduler.add(retry))
    None => () => ()
  }
  Some({
    unload: _ => {
      stop()
      scheduler.add(@toast.dismiss(id))
    },
    update_tagger: _ => (),
  })
}

///|
fn save_failure_component(
  status : @rabbita.Val[SaveStatus],
  live : @rabbita.Val[LiveView],
  language : @rabbita.Val[String],
  document : String,
  retry : @rabbita.Cmd,
) -> @rabbita.Val[@html.Html] {
  let input = status.map3(live, language, (status, live, language) => {
    let detail = if status.kind == "error" { status.detail } else { "" }
    let retryable = !live.error.is_empty() && live.error != "save.access"
    (detail, retryable, language)
  })
  input.switch_by(
    input => {
      let (detail, retryable, language) = input
      if detail.is_empty() {
        return @rabbita.Val::constant(nothing)
      }
      let id = "document-save-error:" + document
      let (state, _) = @rabbita.create_state_with_init(
        init=_ => ((), @rabbita.none),
        update=(state, _ : Unit, _) => (state, @rabbita.none),
        subscriptions=(_, _) => {
          @sub.custom_sub(
            id,
            Local,
            SaveFailureBinding(
              id,
              @i18n.text(language, detail),
              if retryable {
                @i18n.text(language, "save.retry")
              } else {
                ""
              },
              if retryable {
                Some(retry)
              } else {
                None
              },
            ),
            @sub.SubLoader(load_save_failure),
          )
        },
      )
      state.view(_ => nothing)
    },
    by=input => {
      let (detail, retryable, language) = input
      "\{detail}:\{retryable}:\{language}"
    },
  )
}

///|
extern "js" fn listen_save_shortcut(callback : () -> Unit) -> () -> Unit =
  #|callback=>{
  #| const abort=new AbortController();
  #| window.addEventListener('keydown',event=>{
  #|   if(!(event.metaKey||event.ctrlKey)||event.altKey||event.shiftKey||event.key.toLowerCase()!=='s')return;
  #|   event.preventDefault();event.stopImmediatePropagation();
  #|   if(!event.repeat&&!document.querySelector('dialog:modal'))callback();
  #| },{capture:true,signal:abort.signal});
  #| return()=>abort.abort();
  #|}
