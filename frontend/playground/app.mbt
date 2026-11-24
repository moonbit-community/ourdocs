///|
#derive(Eq)
priv struct Transport {
  paused : Bool
  pending : Int32
  mounted : Bool
}

///|
priv enum TransportMsg {
  Tick
  Toggle
  Deliver
  Mounted
}

///|
priv struct Packet {
  left : Bool
  data : Bytes
}

///|
fn main {
  @rabbita.new(() => {
    let (language, set_language) = @rabbita.create_state_with_init(
      init=_ => {
        let language = @i18n.locale(saved_language()).id
        apply_language(language, @i18n.locale(language).tag)
        (language, @rabbita.none)
      },
      update=(_, language, _) => {
        apply_language(language, @i18n.locale(language).tag)
        (language, @rabbita.none)
      },
    )
    let initial = sample_document("en")
    let alice = @collab.Session::new(client_id=client_id(), initial~).unwrap()
    let bob = @collab.Session::join(
      client_id=client_id(),
      alice.export_update(),
    ).unwrap()
    let packets : Array[Packet] = []
    alice.observe_updates("wire", data => packets.push({ left: true, data, }))
    bob.observe_updates("wire", data => packets.push({ left: false, data, }))
    fn deliver() {
      // Drain only the current batch. Cleanup packets produced by an import
      // remain queued for the next tick, preventing observer reentrancy.
      let batch = packets.copy()
      packets.clear()
      for packet in batch {
        (if packet.left { bob } else { alice }).receive(packet.data) |> ignore
      }
    }
    let (transport, emit) = @rabbita.create_state_with_init(
      init=_ => ({ paused: false, pending: 0, mounted: true, }, @rabbita.none),
      update=(state, message, _) => {
        let state = match message {
          Tick => {
            if !state.paused {
              deliver()
            }
            state
          }
          Toggle => {
            if state.paused {
              deliver()
            }
            { ..state, paused: !state.paused, }
          }
          Deliver => {
            deliver()
            state
          }
          Mounted => { ..state, mounted: !state.mounted, }
        }
        ({ ..state, pending: packets.length(), }, @rabbita.none)
      },
      subscriptions=(_, emit) => @sub.every(40, emit(Tick)),
    )
    let left = editor_panel(alice, "editor.left", language)
    let right = transport.switch_by(
      state => {
        if state.mounted {
          editor_panel(bob, "editor.right", language)
        } else {
          language.view(language => {
            @html.div(
              class="unmounted-panel",
              @i18n.text(language, "editor.unmounted"),
            )
          })
        }
      },
      by=state => state.mounted.to_string(),
    )
    let panels = left.view2(right, (left, right) => {
      @html.div(class="editor-columns", [left, right])
    })
    let toasts = @toast.view(
      language.map(language => {
        (
          @i18n.text(language, "toast.notifications"),
          @i18n.text(language, "toast.dismiss"),
        )
      }),
    )
    language.view5(transport, panels, @tooltip.view(), toasts, (
      language,
      transport,
      panels,
      tooltip,
      toasts,
    ) => {
      let choices = @i18n.locales.map(locale => {
        @html.button(
          class=if language == locale.id { "locale active" } else { "locale" },
          on_click=set_language(locale.id),
          attrs=@html.Attrs::build()
            .lang(locale.tag)
            .aria_pressed(if language == locale.id { "true" } else { "false" }),
          locale.label,
        )
      })
      @html.div([
        tooltip,
        toasts,
        @html.header(class="playground-header", [
          @html.a(href="/", class="wordmark", "ourdocs"),
          @html.span(class="header-divider", "/"),
          @html.span(@i18n.text(language, "editor.title")),
          @html.nav(
            class="locale-switch",
            attrs=@html.Attrs::build().aria_label(
              @i18n.text(language, "editor.language"),
            ),
            choices,
          ),
        ]),
        @html.main_(class="playground", [
          @html.div(class="playground-title", [
            @html.div([
              @html.h1(@i18n.text(language, "editor.title")),
              @html.p(@i18n.text(language, "editor.description")),
            ]),
            @html.span(
              class=if transport.paused {
                "sync-status paused"
              } else {
                "sync-status"
              },
              attrs=@html.Attrs::build().role("status"),
              @i18n.text(
                language,
                if transport.paused {
                  "editor.paused"
                } else {
                  "editor.connected"
                },
              ),
            ),
          ]),
          @html.div(class="sync-controls", [
            @html.button(
              class="button",
              on_click=emit(Toggle),
              @i18n.text(
                language,
                if transport.paused {
                  "editor.resume"
                } else {
                  "editor.pause"
                },
              ),
            ),
            @html.button(
              class="button secondary",
              disabled=transport.pending == 0,
              on_click=emit(Deliver),
              @i18n.text(language, "editor.deliver"),
            ),
            @html.span(
              class="pending-count",
              @i18n.text(language, "editor.pending", params={
                "count": transport.pending.to_string(),
              }),
            ),
            @html.button(
              class="text-button mount-button",
              on_click=emit(Mounted),
              @i18n.text(
                language,
                if transport.mounted {
                  "editor.remove"
                } else {
                  "editor.restore"
                },
              ),
            ),
          ]),
          panels,
          @html.section(class="playground-help", [
            @html.p(@i18n.text(language, "editor.instructions")),
            @html.p(@i18n.text(language, "editor.concurrent")),
          ]),
          @html.footer(
            class="preview-note",
            @i18n.text(language, "editor.previewNote"),
          ),
        ]),
      ])
    })
  }).mount("app")
}

///|
fn sample_document(language : String) -> @core.Document {
  {
    blocks: [
      Text("title", Heading(1), [
        { text: @i18n.text(language, "editor.sample.title"), marks: [], },
      ]),
      @core.Block::paragraph(
        "intro",
        @i18n.text(language, "editor.sample.intro"),
      ),
      Quote("together", [
        Text("quote", Paragraph, [
          {
            text: @i18n.text(language, "editor.sample.quote"),
            marks: [Italic],
          },
        ]),
      ]),
      @core.Block::paragraph(
        "ending",
        @i18n.text(language, "editor.sample.end"),
      ),
    ],
  }
}

///|
extern "js" fn client_id() -> UInt64 =
  #|() => { const values = crypto.getRandomValues(new Uint32Array(2)); return BigInt(values[0] & 0x1fffff) * 4294967296n + BigInt(values[1]); }

///|
extern "js" fn saved_language() -> String =
  #|() => { try { return localStorage.getItem('ourdocs.language') || 'en'; } catch { return 'en'; } }

///|
extern "js" fn apply_language(language : String, tag : String) -> Unit =
  #|(language, tag) => { document.documentElement.lang = tag; try { localStorage.setItem('ourdocs.language', language); } catch {} }
