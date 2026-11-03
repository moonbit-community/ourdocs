///|
struct SaveState {
  updated_at : String
  revision : Int32
  acknowledged : Bytes
  observed : Bytes
  in_flight : Bytes?
  busy : Bool
  error : String
  changed_at : Double
  conflicts : Int32
  deferred : Response?
} derive(Eq)

///|
enum SaveMsg {
  ContentChanged
  SaveTick
  SaveNow
  SavedResponse(Response)
}

///|
suberror DocumentLifetime {
  DocumentLifetime(String, @collab.Session, @rabbita.Emit[SaveMsg])
}

///|
fn load_document_lifetime(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is DocumentLifetime(key, session, emit) else { return None }
  let mut tagger = emit
  set_unsaved(key, false)
  session.observe_updates(key, _ => {
    // Updates can arrive inside a yrs transaction: schedule export afterward.
    // Guard navigation synchronously, before the next render or save tick.
    set_unsaved(key, true)
    scheduler.add(tagger(ContentChanged))
  })
  Some({
    unload: _ => {
      session.unobserve_updates(key)
      remove_unsaved(key)
      session.destroy()
    },
    update_tagger: payload => {
      if payload is DocumentLifetime(_, _, updated) {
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
  let baseline = session.export_update()
  let (saved, emit) = @rabbita.create_state_with_init(
    init=_ => {
      (
        {
          updated_at: data.content.updated_at,
          revision: data.content.revision,
          acknowledged: baseline,
          observed: baseline,
          in_flight: None,
          busy: false,
          error: "",
          changed_at: clock_ms(),
          conflicts: 0,
          deferred: None,
        },
        @rabbita.none,
      )
    },
    update=(state, message, emit) => {
      match message {
        ContentChanged => {
          let current = session.export_update()
          if current == state.observed {
            (state, @rabbita.none)
          } else {
            (
              { ..state, observed: current, changed_at: clock_ms(), },
              @rabbita.none,
            )
          }
        }
        SaveTick if !session.view().composing &&
          state.deferred is Some(response) =>
          ({ ..state, deferred: None, }, emit(SavedResponse(response)))
        SaveTick if !state.busy &&
          state.observed != state.acknowledged &&
          state.error.is_empty() &&
          !session.view().composing &&
          clock_ms() - state.changed_at >= 650.0 => (state, emit(SaveNow))
        SaveTick => (state, @rabbita.none)
        SaveNow => {
          let bytes = session.export_update()
          if state.busy ||
            session.view().composing ||
            bytes == state.acknowledged {
            (state, @rabbita.none)
          } else {
            (
              { ..state, in_flight: Some(bytes), busy: true, error: "", },
              request(
                "/api/documents/\{encoded(data.document.id)}/state",
                "PUT",
                {
                  "state": @base64.encode(bytes[:]),
                  "schema_version": 1,
                  "revision": state.revision,
                },
                emit.map(response => SavedResponse(response)),
              ),
            )
          }
        }
        SavedResponse(response) =>
          // Never import or acknowledge over the browser-owned IME buffer.
          if session.view().composing {
            ({ ..state, deferred: Some(response), }, @rabbita.none)
          } else if response.status == 200 || response.status == 409 {
            try {
              let content : StoredState = @json.from_json(response.data)
              if content.schema_version != 1 ||
                content.revision < state.revision {
                fail("Invalid save response")
              }
              let bytes = @base64.decode(content.state)
              let canonical = @collab.Session::join(
                client_id=client_id(),
                bytes,
              ).unwrap()
              canonical.destroy()
              // Undo retention and server garbage collection can encode equivalent
              // CRDT states differently. Acknowledge the captured request, not
              // byte equality with a newly decoded server replica.
              let no_new_edits = state.in_flight ==
                Some(session.export_update())
              session.receive(bytes).unwrap()
              let current = session.export_update()
              let conflicts = if response.status == 409 {
                state.conflicts + 1
              } else {
                0
              }
              let acknowledged = if response.status == 200 && no_new_edits {
                current
              } else {
                state.acknowledged
              }
              let dirty = current != acknowledged
              set_unsaved(key, dirty)
              (
                {
                  ..state,
                  updated_at: content.updated_at,
                  revision: content.revision,
                  acknowledged,
                  observed: current,
                  in_flight: None,
                  busy: false,
                  error: if conflicts >= 3 {
                    "save.conflict"
                  } else {
                    ""
                  },
                  conflicts,
                  changed_at: clock_ms() - 650.0,
                },
                @rabbita.batch([
                  on_saved((data.document.id, content.updated_at)),
                  if dirty && conflicts < 3 {
                    @cmd.delay(emit(SaveNow), 100)
                  } else {
                    @rabbita.none
                  },
                ]),
              )
            } catch {
              _ =>
                (
                  { ..state, busy: false, error: "save.invalid", },
                  @rabbita.none,
                )
            }
          } else {
            let error = match response.status {
              401 => "save.session"
              404 => "save.access"
              413 => "save.tooLarge"
              400 => "save.invalid"
              _ => "save.failed"
            }
            ({ ..state, busy: false, error, }, @rabbita.none)
          }
      }
    },
    subscriptions=(_, emit) => {
      @sub.batch([
        @sub.every(250, emit(SaveTick)),
        @sub.custom_sub(
          key,
          Local,
          DocumentLifetime(key, session, emit),
          @sub.SubLoader(load_document_lifetime),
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
    let dirty = saved.observed != saved.acknowledged
    div(class="document-savebar", [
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
          (!dirty && saved.error.is_empty()),
        on_click=emit(SaveNow),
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
