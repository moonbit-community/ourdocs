///|
enum LiveMsg {
  RefreshLive
  LiveTick
  RetryLive
}

///|
suberror LiveBinding {
  LiveBinding(LiveProvider, @rabbita.Emit[LiveMsg])
}

///|
fn load_live_binding(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is LiveBinding(provider, emit) else { return None }
  let mut tagger = emit
  provider.start(() => scheduler.add(tagger(RefreshLive)))
  Some({
    unload: _ => provider.destroy(),
    update_tagger: payload => {
      if payload is LiveBinding(_, updated) {
        tagger = updated
      }
    },
  })
}

///|
fn document_editor_component(
  data : DocumentData,
  language : @rabbita.Val[String],
  on_saved : @rabbita.Emit[(String, String)],
) -> @rabbita.Val[@html.Html] {
  let initial = try {
    if data.content.schema_version != 1 {
      fail("Incompatible document schema")
    }
    @base64.decode(data.content.state)
  } catch {
    _ =>
      return language.view(language => {
        failure_view(language, "server", @nav.load(pathname()))
      })
  }
  let replica = client_id()
  let session = match @collab.Session::join(client_id=replica, initial) {
    Ok(session) => session
    Err(_) =>
      return language.view(language => {
        failure_view(language, "server", @nav.load(pathname()))
      })
  }
  let key = "document:\{data.document.id}:\{replica}"
  let provider = LiveProvider::new(session, key, data.document.id, data.content)
  let (saved, emit) = @rabbita.create_state_with_init(
    init=_ => (provider.view, @rabbita.none),
    update=(previous, message, _) => {
      match message {
        LiveTick => provider.tick()
        RetryLive =>
          if provider.ready {
            provider.flush()
          } else {
            provider.retry()
          }
        RefreshLive => ()
      }
      let current = provider.view
      (
        current,
        if current.updated_at != previous.updated_at {
          on_saved((data.document.id, current.updated_at))
        } else {
          @rabbita.none
        },
      )
    },
    subscriptions=(_, emit) => {
      @sub.batch([
        @sub.every(100, emit(LiveTick)),
        @sub.custom_sub(
          key,
          Local,
          LiveBinding(provider, emit),
          @sub.SubLoader(load_live_binding),
        ),
      ])
    },
  )
  let editor = @browser.create(
    session,
    label=language.map(language => @i18n.text(language, "save.body")),
    unsupported=language.map(language => {
      @i18n.text(language, "editor.unsupported")
    }),
  )
  let toolbar = @editor_ui.toolbar(editor, language)
  let body = editor.view.view2(toolbar, (view, toolbar) => {
    div(class="document-editing", [toolbar, view])
  })
  let status = saved.view3(language, editor.state, (saved, language, view) => {
    let dirty = saved.dirty
    div(class="document-savebar", [
      span(
        class="connection-status",
        attrs=Attrs::build().data_set("connection-status", saved.connection),
        @i18n.text(language, "sync." + saved.connection),
      ),
      span(
        attrs=Attrs::build()
          .role("status")
          .aria_live("polite")
          .data_set(
            "save-status",
            if !saved.error.is_empty() {
              "error"
            } else if saved.busy {
              "saving"
            } else if dirty {
              "unsaved"
            } else {
              "saved"
            },
          ),
        @i18n.text(
          language,
          if !saved.error.is_empty() {
            saved.error
          } else if saved.busy {
            "save.saving"
          } else if view.composing || dirty {
            "save.unsaved"
          } else {
            "save.saved"
          },
        ),
      ),
      button(
        class="text-button",
        disabled=saved.busy ||
          view.composing ||
          (!dirty && saved.connection == "connected" && saved.error.is_empty()),
        on_click=emit(RetryLive),
        @i18n.text(
          language,
          if saved.error.is_empty() {
            "save.now"
          } else {
            "save.retry"
          },
        ),
      ),
    ])
  })
  let locale = language.view(language => {
    set_leave_message(@i18n.text(language, "save.leave"))
    nothing
  })
  let body = body.view2(locale, (body, _) => body)
  body.view4(status, language, saved, (body, status, language, saved) => {
    let doc = data.document
    div(class="reading-area", [
      article(class="document-paper", [
        span(class="reader-file-icon", icon("document")),
        h1(doc.title),
        div(class="document-meta", [
          span(class="author-dot", nothing),
          span(doc.author),
          span(class="meta-separator", "·"),
          span(
            @i18n.text(language, "reader.updated", params={
              "date": short_date(saved.updated_at, @i18n.locale(language).tag),
            }),
          ),
        ]),
        status,
        presence_view(saved, language, provider.self_id),
        body,
        footer(class="document-footer", @i18n.text(language, "save.note")),
      ]),
    ])
  })
}

///|
extern "js" fn clock_ms() -> Double =
  #|() => Date.now()

///|
extern "js" fn client_id() -> UInt64 =
  #|() => { const values = crypto.getRandomValues(new Uint32Array(2)); return BigInt(values[0] & 0x1fffff) * 4294967296n + BigInt(values[1]); }

///|
extern "js" fn set_unsaved(key : String, dirty : Bool) -> Unit =
  #|(key, dirty) => {
  #|  const name = Symbol.for('ourdocs.unsaved');
  #|  if (!window[name]) {
  #|    window[name] = new Map();
  #|    window.addEventListener('beforeunload', event => {
  #|      if ([...window[name].values()].some(Boolean)) { event.preventDefault(); event.returnValue = ''; }
  #|    });
  #|  }
  #|  window[name].set(key, dirty);
  #|}

///|
extern "js" fn remove_unsaved(key : String) -> Unit =
  #|(key) => window[Symbol.for('ourdocs.unsaved')]?.delete(key)

///|
extern "js" fn navigation_allowed() -> Bool =
  #|() => {
  #|  const dirty = window[Symbol.for('ourdocs.unsaved')];
  #|  if (!dirty || ![...dirty.values()].some(Boolean)) return true;
  #|  return window.confirm(window[Symbol.for('ourdocs.leave-message')]);
  #|}

///|
extern "js" fn set_leave_message(message : String) -> Unit =
  #|(message) => { window[Symbol.for('ourdocs.leave-message')] = message; }
