///|
/// One component owns one document, selection, and history. Only its input
/// connection is shared with other mounted editors in the same browser document.
pub(all) struct Editor {
  id : String
  group : @rabbita.Emit[Array[@core.Command]]
  capture : (Int32, Int32) -> (Bytes, Bytes)
  resolve : (Bytes, Bytes) -> (Int32, Int32)?
  view : @rabbita.Val[@html.Html]
  state : @rabbita.Val[@collab.View]
  dispatch : @rabbita.Emit[@core.Command]
  read : () -> @core.Snapshot
  focus : @rabbita.Cmd
}

///|
#derive(ToJson)
priv struct WireLeaf {
  id : String
  start : Int32
  text : String
  list : Bool
}

///|
#derive(ToJson)
priv struct Wire {
  text : String
  anchor : Int32
  focus : Int32
  readOnly : Bool
  composing : Bool
  leaves : Array[WireLeaf]
  peers : Array[@collab.RemoteCursor]
}

///|
#derive(FromJson)
priv struct BrowserEvent {
  kind : String
  start : Int32
  end : Int32
  text : String
  anchor : Int32
  focus : Int32
}

///|
priv enum Msg {
  Dispatch(@core.Command)
  Group(Array[@core.Command])
  Refresh
}

///|
fn wire(state : @collab.View) -> String {
  let snapshot = state.snapshot
  {
    text: snapshot.document.plain_text(),
    anchor: snapshot.document.offset_of(snapshot.selection.anchor),
    focus: snapshot.document.offset_of(snapshot.selection.focus),
    peers: state.peers,
    readOnly: state.read_only,
    composing: state.composing,
    leaves: snapshot.document
    .leaves()
    .map(leaf => WireLeaf::{
      id: leaf.id,
      start: leaf.start,
      text: leaf.text,
      list: leaf.kind.is_list(),
    }),
  }
  .to_json()
  .stringify()
}

///|
#external
priv type Bridge

///|
priv suberror InputBinding {
  InputBinding(String, @collab.Session, String, @rabbita.Emit[Msg])
}

///|
fn load_binding(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is InputBinding(id, session, initial, emit) else { return None }
  let mut tagger = emit
  let bridge = register(
    id,
    initial,
    raw => {
      try {
        let event : BrowserEvent = @json.from_json(@json.parse(raw))
        // EditContext and rapid key events need the new logical selection before
        // the next animation frame. Rabbita renders the committed session later.
        apply_input(session, event)
        // Establish composition ownership before the first text update without
        // writing the old projection into the browser-owned IME buffer.
        if event.kind != "compositionstart" {
          sync_bridge(id, wire(session.view()))
        } else {
          suspend_peer_bridge(id)
        }
      } catch {
        _ => ()
      }
    },
    input_context(),
  )
  session.observe(id, () => scheduler.add(tagger(Refresh)))
  Some({
    unload: _ => {
      session.unobserve(id)
      dispose(bridge)
    },
    update_tagger: payload => {
      if payload is InputBinding(_, _, _, updated) {
        tagger = updated
      }
    },
  })
}

///|
fn synchronize(id : String, session : @collab.Session) -> @rabbita.Cmd {
  // Pointer input updates the session synchronously. An older render command
  // must not restore its captured caret over a newer in-progress drag.
  @cmd.custom_cmd(
    _ => sync_bridge(id, wire(session.view())),
    kind=@cmd.after_render,
  )
}

///|
fn apply_input(session : @collab.Session, event : BrowserEvent) -> Unit {
  match event.kind {
    "focus" => session.set_focused(true)
    "blur" => session.set_focused(false)
    "select" => session.dispatch(Select(event.anchor, event.focus))
    "text" => {
      session.dispatch(Replace(event.start, event.end, event.text))
      session.dispatch(Select(event.anchor, event.focus))
    }
    "replace" => session.dispatch(Replace(event.start, event.end, event.text))
    "compositionstart" => session.dispatch(BeginComposition)
    "compositionend" => session.dispatch(EndComposition)
    "enter" => session.dispatch(Insert("\n"))
    "backspace" => session.dispatch(Backspace)
    "bulleted-list" => session.dispatch(SetKind(BulletedList))
    "numbered-list" => session.dispatch(SetKind(NumberedList))
    "bold" => session.dispatch(ToggleMark(Bold))
    "italic" => session.dispatch(ToggleMark(Italic))
    "code" => session.dispatch(ToggleMark(Code))
    "undo" => session.dispatch(Undo)
    "redo" => session.dispatch(Redo)
    _ => ()
  }
}

///|
/// Create inside a Rabbita component scope. Labels belong to the caller's locale
/// catalog. Subscribe to `state` or call `read()` to obtain the current snapshot.
pub fn create(
  session : @collab.Session,
  label~ : @rabbita.Val[String],
  unsupported~ : @rabbita.Val[String],
  on_change? : @rabbita.Emit[@core.Document],
) -> Editor {
  let initial = session.view()
  let id = next_editor_id()
  let (state, emit) = @rabbita.create_state_with_init(
    init=_ => (initial, @rabbita.none),
    update=(previous, msg, _) => {
      match msg {
        Dispatch(command) => {
          if command is SetReadOnly(_) {
            finish_bridge(id)
          }
          session.dispatch(command)
        }
        Group(commands) => session.dispatch_group(commands)
        Refresh => ()
      }
      let updated = session.view()
      let notification = if previous.snapshot.document !=
        updated.snapshot.document &&
        on_change is Some(notify) {
        notify(updated.snapshot.document)
      } else {
        @rabbita.none
      }
      (updated, @rabbita.batch([synchronize(id, session), notification]))
    },
    subscriptions=(state, emit) => {
      @sub.custom_sub(
        "blocks:\{id}",
        Local,
        InputBinding(id, session, wire(state), emit),
        @sub.SubLoader(load_binding),
      )
    },
  )
  let view = state.view3(label, unsupported, (state, label, unsupported) => {
    if !supported() {
      @html.div(
        class="blocks-unsupported",
        attrs=@html.Attrs::build().role("status"),
        unsupported,
      )
    } else {
      let snapshot = state.snapshot
      @html.div(class="blocks-editor", [
        @html.div(
          id~,
          class="blocks-surface",
          attrs=@html.Attrs::build()
            .role("textbox")
            .tabindex(0)
            .aria_label(label)
            .aria_multiline("true")
            .aria_readonly(if state.read_only { "true" } else { "false" })
            .contenteditable("false")
            .data_set("blocks-editor", id),
          render_blocks(snapshot.document.blocks),
        ),
        @html.div(
          class="blocks-caret",
          attrs=@html.Attrs::build()
            .data_set("blocks-caret", id)
            .aria_hidden("true"),
          @html.nothing,
        ),
      ])
    }
  })
  {
    id,
    group: emit.map(commands => Group(commands)),
    capture: (start, end) => session.selection_range_anchors(start~, end~),
    resolve: (anchor, focus) => {
      session
      .resolve_selection(anchor, focus)
      .map(selection => {
        let document = session.view().snapshot.document
        (
          document.offset_of(selection.anchor),
          document.offset_of(selection.focus),
        )
      })
    },
    view,
    state,
    dispatch: emit.map(command => Dispatch(command)),
    read: () => session.view().snapshot,
    focus: @cmd.custom_cmd(_ => focus_bridge(id), kind=@cmd.after_render),
  }
}

///|
/// Dispatch a toolbar command and restore editor focus without moving selection.
pub fn Editor::command(self : Editor, command : @core.Command) -> @rabbita.Cmd {
  @rabbita.batch([(self.dispatch)(command), self.focus])
}

///|
fn render_run(run : @core.Run) -> @html.Html {
  let mut result = @html.text(run.text)
  for mark in run.marks {
    result = match mark {
      Bold => @html.strong(result)
      Italic => @html.em(result)
      Code => @html.code(result)
      Link(url) =>
        @html.a(
          href=url,
          rel="noopener noreferrer",
          attrs=@html.Attrs::build().tabindex(-1),
          result,
        )
    }
  }
  result
}

///|
fn render_blocks(blocks : Array[@core.Block]) -> Array[@html.Html] {
  let output : Array[@html.Html] = []
  let items : Array[@html.Html] = []
  let mut list_kind : @core.TextKind = Paragraph
  fn flush() {
    if !items.is_empty() {
      output.push(
        @html.node(
          if list_kind == BulletedList {
            "ul"
          } else {
            "ol"
          },
          @html.Attrs::build(),
          items.copy(),
        ),
      )
      items.clear()
    }
  }
  for block in blocks {
    if block is Text(_, kind, _) && kind.is_list() {
      if kind != list_kind {
        flush()
      }
      list_kind = kind
    } else {
      flush()
    }
    let rendered = match block {
      Quote(id, children) =>
        @html.blockquote(
          attrs=@html.Attrs::build().data_set("quote-id", id),
          render_blocks(children),
        )
      Text(id, kind, runs) => {
        let tag = match kind {
          Paragraph => "p"
          Heading(level) => "h\{level}"
          BulletedList | NumberedList => "li"
        }
        @html.node(
          tag,
          @html.Attrs::build().data_set("block-id", id),
          if runs.is_empty() {
            [@html.br()]
          } else {
            runs.map(render_run)
          },
        )
      }
    }
    if block is Text(_, kind, _) && kind.is_list() {
      items.push(rendered)
    } else {
      output.push(rendered)
    }
  }
  flush()
  output
}

///|
extend Wire with ToJson::{to_json}

///|
pub fn Editor::commands(
  self : Editor,
  commands : Array[@core.Command],
) -> @rabbita.Cmd {
  @rabbita.batch([(self.group)(commands), self.focus])
}

///|
/// Read-only viewport geometry for component-owned menus and toolbars.
pub extern "js" fn selection_bounds(id : String) -> String =
  #|(id) => JSON.stringify(document[Symbol.for('ourdocs.blocks.input.v1')]?.geometry(id) || null)
