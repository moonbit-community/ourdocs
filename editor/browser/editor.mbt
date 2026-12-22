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
  folded_headings : @rabbita.Val[Set[String]]
  set_heading_fold : @rabbita.Emit[(String, Bool)]
  dispatch : @rabbita.Emit[@core.Command]
  read : () -> @core.Snapshot
  would_move_block : (@core.Command) -> Bool
  focus : @rabbita.Cmd
  images_enabled : Bool
  choose_image : (ImagePlacement) -> @rabbita.Cmd
  clipboard : (String, @rabbita.Emit[Bool]) -> @rabbita.Cmd
  grid_clipboard : (String, FixedArray[ImageFile], (@rabbita.Cmd) -> Unit) -> String
  copy_grid_fragment : (@core.Fragment, @rabbita.Emit[Bool]) -> @rabbita.Cmd
  paste_grid_content : (String, Array[String], Array[String], ClipboardContent) -> @rabbita.Cmd
  paste_choice : (String, Int32) -> @rabbita.Cmd
  paste_choice_valid : (Int32) -> Bool
  paste_choice_cancel : (Int32) -> @rabbita.Cmd
}

///|
#derive(ToJson)
priv struct WireLeaf {
  id : String
  start : Int32
  text : String
  kind : @core.TextKind
  list : Bool
  code : Bool
  table_cell : Bool
  language : String
  bracket_matching : Bool
  is_atom : Bool
  mention_spans : Array[(Int32, Int32)]
  inline_code_spans : Array[(Int32, Int32)]
  math_spans : Array[(Int32, Int32)]
}

///|
#derive(ToJson)
priv struct Wire {
  text : String
  blockCount : Int32
  anchor : Int32
  focus : Int32
  readOnly : Bool
  composing : Bool
  caretInCode : Bool
  emptyInlineCodes : Array[Int32]
  emptyInlineCodeSide : String
  selectedCode : String?
  leaves : Array[WireLeaf]
  peers : Array[@collab.RemoteCursor]
}

///|
#derive(FromJson, ToJson)
pub(all) struct InputEvent {
  kind : String
  start : Int32
  end : Int32
  text : String
  anchor : Int32
  focus : Int32
  inside_code : Bool?
  empty_code_side : String?
  paste_options : PasteOptions?
}

///|
priv enum Msg {
  Dispatch(@core.Command)
  Group(Array[@core.Command])
  Refresh
  CodeLanguage(String, String)
  CodeFilename(String, String)
  MermaidMode(String, String, Bool)
  SetHeadingFold(String, Bool)
  RevealHeading(String)
}

///|
fn wire(state : @collab.View) -> String {
  let snapshot = state.snapshot
  {
    text: snapshot.document.plain_text(),
    blockCount: snapshot.document.blocks.length(),
    anchor: snapshot.document.offset_of(snapshot.selection.anchor),
    focus: snapshot.document.offset_of(snapshot.selection.focus),
    peers: state.peers,
    readOnly: state.read_only,
    composing: state.composing,
    caretInCode: snapshot.marks.contains(@core.Code),
    emptyInlineCodes: state.empty_inline_code_points.map(point => {
      snapshot.document.offset_of(point)
    }),
    emptyInlineCodeSide: match state.empty_inline_code_side {
      Some(Before) => "before"
      Some(Inside) => "inside"
      Some(After) => "after"
      Some(Selected) => "selected"
      None => ""
    },
    selectedCode: state.selected_empty_code,
    leaves: snapshot.document
    .leaves()
    .map(leaf => WireLeaf::{
      id: leaf.id,
      start: leaf.start,
      text: leaf.text,
      kind: leaf.kind,
      list: leaf.kind.is_list(),
      code: leaf.kind.is_code(),
      table_cell: snapshot.document.table_location(leaf.id) is Some(_),
      is_atom: leaf.kind.is_atomic(),
      mention_spans: if leaf.kind.is_code() {
        []
      } else {
        @core.mention_spans(leaf.runs).map(span => {
          (leaf.start + span.0, leaf.start + span.1)
        })
      },
      inline_code_spans: @core.inline_code_spans(leaf.runs),
      math_spans: if leaf.kind.is_code() {
        []
      } else {
        @core.inline_math_spans(leaf.runs).map(span => {
          (leaf.start + span.0, leaf.start + span.1)
        })
      },
      language: leaf.kind.code_language().unwrap_or(""),
      bracket_matching: leaf.kind.is_code() &&
      leaf.kind.code_display().bracket_matching,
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
  InputBinding(
    String,
    @collab.Session,
    String,
    @rabbita.Emit[Msg],
    (String, Array[ImageFile]) -> @rabbita.Cmd?,
    ((@core.BlockDestination, Array[ImageFile]) -> @rabbita.Cmd)?,
    (String) -> ClipboardImageRequest?,
    (() -> @rabbita.Cmd)?,
    Int32?,
    Bool,
  )
}

///|
fn load_binding(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload
    is InputBinding(
      id,
      session,
      initial,
      emit,
      paste_images,
      drop_files,
      clipboard_image,
      backspace_at_start,
      text_limit,
      mermaid,
    ) else {
    return None
  }
  let mut tagger = emit
  let bridge = register(
    id,
    initial,
    raw => {
      try {
        let event : InputEvent = @json.from_json(@json.parse(raw))
        if event.kind == "reveal-heading" {
          scheduler.add(tagger(RevealHeading(event.text)))
          return
        }
        if event.kind == "reveal-mermaid" {
          scheduler.add(tagger(MermaidMode(event.text, "source", true)))
          return
        }
        let before_backspace = if event.kind == "backspace-start" &&
          backspace_at_start is Some(_) {
          Some(session.view())
        } else {
          None
        }
        // EditContext and rapid key events need the new logical selection before
        // the next animation frame. Rabbita renders the committed session later.
        apply_input(session, event, text_limit~)
        if before_backspace is Some(before) &&
          backspace_at_start is Some(move_focus) &&
          !before.read_only &&
          !before.composing &&
          session.view().snapshot == before.snapshot {
          // Fall back to the title only after the editor's block-start rules.
          let { document, selection, .. } = before.snapshot
          // Keep the editor's required paragraph when the body is empty.
          if document.blocks is [first, _, ..] &&
            first.is_empty_paragraph() &&
            selection.focus == { block: first.id(), offset: 0, } {
            session.dispatch(DeleteBlock(first.id()))
            sync_bridge(id, wire(session.view()))
            notify_input_event(id, raw)
          }
          scheduler.add(move_focus())
          return
        }
        // Establish composition ownership before the first text update without
        // writing the old projection into the browser-owned IME buffer.
        if event.kind != "compositionstart" {
          sync_bridge(id, wire(session.view()))
          // Pointer selections share the select event with keyboard navigation.
          // The browser requests scrolling explicitly for keyboard movement.
          match event.kind {
            "select" | "focus" | "blur" => ()
            _ => reveal_caret(id)
          }
        } else {
          suspend_peer_bridge(id)
        }
        notify_input_event(id, raw)
      } catch {
        _ => ()
      }
    },
    raw => {
      let before = session.view().snapshot.document
      let result = clipboard_request(
        session,
        raw,
        clipboard_image~,
        text_limit~,
      )
      let updated = session.view()
      sync_bridge(id, wire(updated))
      let reply : ClipboardReply = @json.from_json(@json.parse(result)) catch {
        _ => empty_clipboard_reply
      }
      if reply.accepted {
        if updated.snapshot.document != before {
          reveal_caret(id)
        }
        notify_paste_options(id, reply.options)
      }
      result
    },
    copy_clipboard_event,
    clipboard_event_fragment,
    clipboard_event_files,
    (html, files) => {
      match paste_images(html, files.iter().to_array()) {
        Some(command) => {
          scheduler.add(command)
          true
        }
        None => false
      }
    },
    drop_files.map(drop => {
      (block, after, placement, files) => {
        let destination : @core.BlockDestination = match placement {
          "replace-empty" => ReplaceEmpty(block)
          "after-heading-section" => AfterHeadingSection(block)
          _ if after => After(block)
          _ => Before(block)
        }
        scheduler.add(drop(destination, files.iter().to_array()))
      }
    }),
    (start, end) => {
      if text_limit is Some(_) {
        None
      } else {
        begin_text_move(session, id, start, end)
      }
    },
    input_context(),
    syntax_bridge(id),
    if mermaid {
      root => {
        bind_mermaid_previews(root, (block, source, width, height) => {
          session.record_mermaid_geometry(block, source, width, height)
        })
      }
    } else {
      _ => () => ()
    },
    create_drop_indicator,
  )
  session.index_text()
  session.observe(id, () => scheduler.add(tagger(Refresh)))
  Some({
    unload: _ => {
      session.unobserve(id)
      dispose(bridge)
      if text_limit is Some(_) {
        session.destroy()
      }
    },
    update_tagger: payload => {
      if payload is InputBinding(_, _, _, updated, _, _, _, _, _, _) {
        tagger = updated
      }
    },
  })
}

///|
fn synchronize(
  id : String,
  session : @collab.Session,
  reveal~ : Bool,
) -> @rabbita.Cmd {
  // Peer edits rebase the model selection immediately. Advance the browser
  // input buffer before the next keystroke, even when paint is still pending.
  // Read the live session so a queued command cannot restore an older caret.
  @rabbita.batch([
    @cmd.custom_cmd(_ => {
      sync_bridge(id, wire(session.view()))
      if reveal {
        reveal_caret(id)
      }
    }),
    @cmd.custom_cmd(_ => notify_view_update(id), kind=@cmd.after_render),
  ])
}

///|
extern "js" fn input_time() -> Double =
  #|() => performance.now()

///|
fn apply_input(
  session : @collab.Session,
  event : InputEvent,
  text_limit~ : Int32? = None,
) -> Unit {
  if text_limit is Some(limit) {
    match event.kind {
      "bold"
      | "italic"
      | "underline"
      | "strikethrough"
      | "code"
      | "bulleted-list"
      | "numbered-list" => return
      "enter" | "soft-enter" => {
        let snapshot = session.view().snapshot
        let start = snapshot.document.offset_of(snapshot.selection.anchor)
        let end = snapshot.document.offset_of(snapshot.selection.focus)
        if snapshot.document.plain_text().length() - (end - start).abs() < limit {
          session.dispatch(Insert("\n"), markdown=false)
        }
        return
      }
      _ => ()
    }
  }
  match event.kind {
    "focus" => session.set_focused(true)
    "blur" => session.set_focused(false)
    "select" => {
      let side : @core.EmptyInlineCodeSide? = match event.empty_code_side {
        Some("before") => Some(Before)
        Some("inside") => Some(Inside)
        Some("after") => Some(After)
        _ => None
      }
      if event.anchor == event.focus && side is Some(side) {
        session.dispatch(SelectEmptyInlineCode(event.focus, side))
      } else if event.anchor == event.focus && event.inside_code is Some(inside) {
        session.dispatch(SelectInlineCodeBoundary(event.focus, inside))
      } else {
        session.dispatch(Select(event.anchor, event.focus))
      }
    }
    "select-empty-code" => session.dispatch(SelectEmptyCode)
    "text" => {
      let length = session.view().snapshot.document.plain_text().length()
      if text_limit is Some(limit) &&
        length - (event.end - event.start) + event.text.length() > limit {
        return
      }
      session.dispatch(
        InputText(event.start, event.end, event.text),
        typed_at=input_time(),
        markdown=text_limit is None,
      )
      let view = session.view()
      let document = view.snapshot.document
      let selection = view.snapshot.selection
      if document.plain_text().length() ==
        length + event.text.length() - (event.end - event.start) &&
        (
          view.empty_inline_code_side is None ||
          event.anchor != document.offset_of(selection.anchor) ||
          event.focus != document.offset_of(selection.focus)
        ) {
        session.dispatch(Select(event.anchor, event.focus))
      }
    }
    "replace" => session.dispatch(Replace(event.start, event.end, event.text))
    "compositionstart" => session.dispatch(BeginComposition)
    "compositionend" => session.dispatch(EndComposition)
    "enter" => session.dispatch(Insert("\n"))
    "soft-enter" => {
      let snapshot = session.view().snapshot
      let code = snapshot.document
        .leaves()
        .any(leaf => {
          leaf.id == snapshot.selection.focus.block && leaf.kind.is_code()
        })
      session.dispatch(Insert(if code { "\n" } else { "\u2028" }))
    }
    "backspace" | "backspace-start" => session.dispatch(Backspace)
    "delete-forward" => session.dispatch(DeleteForward)
    "backspace-mermaid" | "delete-forward-mermaid" =>
      session.dispatch(
        DeleteWithMermaidPreview(event.text, event.kind == "backspace-mermaid"),
      )
    "indent-list" => session.dispatch(IndentList)
    "outdent-list" => session.dispatch(OutdentList)
    "indent-code" => session.dispatch(IndentCode(false))
    "outdent-code" => session.dispatch(IndentCode(true))
    "exit-code" => session.dispatch(ExitCode)
    "trailing-paragraph" => session.dispatch(EnsureTrailingParagraph)
    "table-next" => session.dispatch(NavigateTable(false))
    "table-previous" => session.dispatch(NavigateTable(true))
    "table-submit" => session.dispatch(SubmitTableCell)
    "list-content-enter" => session.dispatch(ModifiedEnter)
    "bulleted-list" => session.dispatch(SetKind(BulletedList))
    "numbered-list" => session.dispatch(SetKind(NumberedList))
    "bold" => session.dispatch(ToggleMark(Bold))
    "italic" => session.dispatch(ToggleMark(Italic))
    "underline" => session.dispatch(ToggleMark(Underline))
    "strikethrough" => session.dispatch(ToggleMark(Strikethrough))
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
  code_language? : @rabbita.Val[String],
  code_language_picker~ : (CodeLanguagePicker) -> @html.Html = native_code_language_picker,
  code_language_renderer? : @rabbita.Val[CodeLanguageRenderer],
  code_display_options? : @rabbita.Val[CodeSettingsRenderer],
  copy_code? : @rabbita.Val[String],
  copy_feedback? : @rabbita.Val[CodeCopyLabels],
  code_copy_button? : (CodeCopyButton) -> @html.Html,
  plain_text? : @rabbita.Val[String],
  word_wrap? : @rabbita.Val[String],
  code_view_labels? : @rabbita.Val[CodeViewLabels],
  mermaid_labels? : @rabbita.Val[MermaidLabels],
  mermaid_picker~ : (MermaidLayoutPicker) -> @html.Html = native_mermaid_picker,
  continue_writing? : @rabbita.Val[String],
  paragraph_placeholder? : @rabbita.Val[String],
  heading_fold_labels? : @rabbita.Val[HeadingFoldLabels],
  selection_handle_labels? : @rabbita.Val[(String, String)],
  table_labels? : @rabbita.Val[TableLabels],
  table_block_actions? : @rabbita.Val[String],
  table_fill_column_label? : @rabbita.Val[String],
  todo_label? : @rabbita.Val[String],
  todo_due_badge? : @rabbita.Val[TodoDueRenderer],
  images? : @rabbita.Val[Map[String, ImageDisplay]],
  image_labels? : @rabbita.Val[ImageLabels],
  choose_image~ : (ImagePlacement) -> @rabbita.Cmd = _ => @rabbita.none,
  paste_images~ : (ImagePlacement, Array[ImageFile]) -> @rabbita.Cmd = (_, _) => {
    @rabbita.none
  },
  drop_files? : (@core.BlockDestination, Array[ImageFile]) -> @rabbita.Cmd,
  render_attachment? : @rabbita.Val[AttachmentRenderer],
  paste_rich_images? : (
    ClipboardDestination,
    @core.Fragment,
    Array[(String, ClipboardImageSource)],
  ) -> @rabbita.Cmd,
  image_action~ : (String, String) -> @rabbita.Cmd = (_, _) => @rabbita.none,
  clipboard_image~ : (String) -> ClipboardImageRequest? = _ => None,
  backspace_at_start? : () -> @rabbita.Cmd,
) -> Editor {
  let initial = session.view()
  let id = next_editor_id()
  let receive_images = fn(html : String, files : Array[ImageFile]) {
    let view = session.view()
    if images is None ||
      view.read_only ||
      view.composing ||
      view.snapshot.selected_leaves().any(leaf => leaf.kind.is_code()) {
      return None
    }
    let doc = view.snapshot.document
    let selection = view.snapshot.selection
    let (anchor, focus) = session.selection_range_anchors(
      start=doc.offset_of(selection.anchor),
      end=doc.offset_of(selection.focus),
    )
    let placement = AtSelection(selection.focus.block, anchor, focus)
    if paste_rich_images is Some(paste) &&
      decode_clipboard_images(html, files) is Some((fragment, sources)) {
      Some(paste(TextSelection(anchor, focus), fragment, sources))
    } else if !files.is_empty() {
      Some(paste_images(placement, files))
    } else {
      None
    }
  }
  let (editor_state, emit) = @rabbita.create_state_with_init(
    init=_ => ((initial, Set([]), Map([])), @rabbita.none),
    update=(model, msg, _) => {
      let (previous, folded, modes) = model
      let mut folded = folded
      let mut modes = modes
      let mut restore = @rabbita.none
      match msg {
        Dispatch(command) => {
          if command is SetReadOnly(_) {
            finish_bridge(id)
          }
          session.dispatch(command)
        }
        Group(commands) => session.dispatch_group(commands)
        Refresh => ()
        SetHeadingFold(id, collapsed) =>
          folded = set_heading_fold(session, folded, id, collapsed)
        RevealHeading(id) => {
          folded = folded.copy()
          folded.remove(id) |> ignore
        }
        CodeFilename(block, filename) =>
          session.dispatch(RenameCodeBlock(block, filename.trim().to_owned()))
        MermaidMode(block, mode, focus_source) => {
          let view = session.view()
          let { document, selection, .. } = view.snapshot
          guard !view.composing &&
            ["source", "split", "preview"].contains(mode) &&
            document.block(block) is Some(Text(_, kind, _)) &&
            kind.code_language() == Some("mermaid") else {
            return (model, @rabbita.none)
          }
          modes = modes.copy()
          modes[block] = mode
          if view.selected_empty_code == Some(block) ||
            (
              mode == "preview" &&
              selection.anchor.block == block &&
              selection.focus.block == block &&
              selection.anchor != selection.focus
            ) {
            let caret = document.offset_of(selection.focus)
            session.dispatch(Select(caret, caret))
          }
          if focus_source && mode != "preview" && !previous.read_only {
            let snapshot = session.view().snapshot
            if snapshot.selection.focus.block != block &&
              snapshot.document
              .leaves()
              .iter()
              .find_first(leaf => leaf.id == block)
              is Some(leaf) {
              session.dispatch(Select(leaf.start, leaf.start))
            }
            restore = @cmd.custom_cmd(
              _ => {
                focus_bridge(id)
                reveal_caret(id)
              },
              kind=@cmd.after_render,
            )
          } else if focus_source && previous.read_only {
            restore = @cmd.custom_cmd(
              _ => focus_mermaid_layout(id, block),
              kind=@cmd.after_render,
            )
          }
        }
        CodeLanguage(block, language) =>
          if @core.is_code_language(language) &&
            !previous.composing &&
            !previous.read_only {
            let doc = session.view().snapshot.document
            if doc.leaves().iter().find_first(leaf => leaf.id == block)
              is Some(leaf) &&
              leaf.kind.is_code() {
              let selection = session.view().snapshot.selection
              session.dispatch_group([
                Select(leaf.start, leaf.start),
                SetKind(CodeBlock(language)),
                Select(
                  doc.offset_of(selection.anchor),
                  doc.offset_of(selection.focus),
                ),
              ])
              if language == "mermaid" &&
                leaf.kind.code_language() != Some("mermaid") {
                modes = modes.copy()
                modes[block] = "source"
              }
            }
          }
      }
      let updated = session.view()
      let document_changed = previous.snapshot.document !=
        updated.snapshot.document
      if document_changed &&
        msg is (Dispatch(_) | Group(_)) &&
        !updated.composing &&
        session.is_focused() {
        let block = updated.snapshot.selection.focus.block
        if updated.snapshot.document.block(block) is Some(Text(_, kind, _)) &&
          kind.code_language() == Some("mermaid") &&
          !(previous.snapshot.document.block(block) is Some(Text(_, kind, _)) &&
          kind.code_language() == Some("mermaid")) {
          modes = modes.copy()
          modes[block] = "source"
        }
      }
      if !folded.is_empty() &&
        (
          document_changed ||
          previous.snapshot.selection != updated.snapshot.selection
        ) {
        folded = visible_selection(folded, updated.snapshot)
      }
      let notification = if document_changed && on_change is Some(notify) {
        notify(updated.snapshot.document)
      } else {
        @rabbita.none
      }
      // A refresh can come from a peer. Follow the result of local editing
      // commands, leaving pointer selections and display changes to their UI.
      let reveal = match msg {
        Dispatch(Select(_, _) | SetReadOnly(_)) => false
        Dispatch(Undo | Redo | DeleteForward | Backspace) => document_changed
        Dispatch(_) | Group(_) =>
          previous.snapshot.selection != updated.snapshot.selection
        _ => false
      }
      (
        (updated, folded, modes),
        @rabbita.batch([
          synchronize(id, session, reveal~),
          notification,
          restore,
        ]),
      )
    },
    subscriptions=(model, emit) => {
      let (state, _, _) = model
      @sub.batch([
        @sub.custom_sub(
          "blocks:\{id}",
          Local,
          InputBinding(
            id,
            session,
            wire(state),
            emit,
            receive_images,
            drop_files,
            clipboard_image,
            backspace_at_start,
            None,
            true,
          ),
          @sub.SubLoader(load_binding),
        ),
        code_resize_subscription(id, emit.map(command => Dispatch(command))),
      ])
    },
  )
  let state = editor_state.map(model => model.0)
  let builtin_copy = if code_copy_button is None {
    Some(code_controls(session))
  } else {
    None
  }
  let copies = match builtin_copy {
    Some((copies, _)) => copies
    None => @rabbita.Val::constant({ states: Map([]), next: 0, })
  }
  let code_labels = code_language
    .unwrap_or(label.map(_ => "Code language"))
    .map3(
      copy_code.unwrap_or(label.map(_ => "Copy code")),
      plain_text.unwrap_or(label.map(_ => "Plain text")),
      (a, b, c) => (a, b, c),
    )
  let code_labels = code_labels.map2(
    copy_feedback.unwrap_or(
      label.map(_ => { copied: "Copied", failed: "Copy failed. Try again.", }),
    ),
    (labels, feedback) => (labels, feedback),
  )
  let labels = code_labels.map5(
    continue_writing.unwrap_or(label.map(_ => "Click to continue writing")),
    word_wrap.unwrap_or(label.map(_ => "Word wrap")),
    code_view_labels.unwrap_or(
      label.map(_ => {
        filename: "File name",
        settings: "Code settings",
        line_numbers: "Show line numbers",
        bracket_matching: "Match brackets",
        limit_height: "Limit maximum height",
        resize_height: "Resize code block",
      }),
    ),
    code_display_options.unwrap_or(
      @rabbita.Val::constant({
        identity: "",
        render: native_code_display_options,
      }),
    ),
    (code, writing, wrap, extra, settings) => {
      (code, writing, wrap, extra, settings)
    },
  )
  let labels = labels.map2(
    paragraph_placeholder.unwrap_or(label.map(_ => "")),
    (labels, placeholder) => (labels, placeholder),
  )
  let labels = labels.map4(
    table_labels.unwrap_or(
      label.map(_ => {
        table: "Table",
        select_table: "Select table",
        row: "Row",
        column: "Column",
        resize: "Resize column",
        resize_row: "Resize row",
        insert_row: "Insert row",
        insert_column: "Insert column",
        cell: "Select cell",
      }),
    ),
    table_block_actions.unwrap_or(label.map(_ => "")),
    table_fill_column_label.unwrap_or(label.map(_ => "Uses remaining width")),
    (labels, selectors, block_actions, fill_column) => {
      let table_chrome : TableChromeLabels = {
        selectors,
        block_actions,
        fill_column,
      }
      (labels, table_chrome)
    },
  )
  let images_enabled = images is Some(_)
  let labels = labels.map2(todo_label.unwrap_or(label.map(_ => "Task")), (
    labels,
    task,
  ) => (labels, task))
  let labels = labels.map2(
    todo_due_badge.unwrap_or(
      @rabbita.Val::constant({
        identity: ("", 0.0),
        render: default_todo_due_badge,
      }),
    ),
    (labels, badge) => (labels, badge),
  )
  let image_labels = image_labels.unwrap_or(
    label.map(_ => {
      loading: "Loading image…",
      uploading: "Uploading image…",
      processing: "Preparing image…",
      failed: "Image could not be loaded.",
      retry: "Try again",
      view: "View image",
      download: "Download",
    }),
  )
  let images = images.unwrap_or(label.map(_ => Map([])))
  let fold_labels = heading_fold_labels.unwrap_or(
    label.map(_ => { collapse: "Collapse section", expand: "Expand section", }),
  )
  let language_picker = code_language_renderer.unwrap_or(
    @rabbita.Val::constant({
      identity: ("", "", ""),
      render: code_language_picker,
    }),
  )
  let mermaid_labels = mermaid_labels.unwrap_or(
    label.map(_ => {
      layout: "Mermaid layout",
      source: "Source",
      split: "Side by side",
      preview: "Preview",
      loading: "Rendering diagram…",
      invalid: "Check the Mermaid syntax to preview this diagram.",
      unavailable: "Diagram preview is unavailable.",
      edit: "Edit source",
      image: "Mermaid diagram",
      view_controls: "Diagram view controls",
      zoom_in: "Zoom in",
      zoom_out: "Zoom out",
      reset_view: "Reset view",
    }),
  )
  let render_state = editor_state.map5(
    copies,
    fold_labels,
    language_picker,
    mermaid_labels,
    (model, copies, fold_labels, picker, mermaid_labels) => {
      (
        model.0,
        copies,
        HeadingFolds::{ collapsed: model.1, labels: fold_labels, },
        picker,
        MermaidLayout::{
          modes: model.2,
          sizes: model.0.mermaid_sizes,
          labels: mermaid_labels,
        },
      )
    },
  )
  let view = render_state.view6(
    label.map2(
      selection_handle_labels.unwrap_or(
        @rabbita.Val::constant(
          ("Adjust selection start", "Adjust selection end"),
        ),
      ),
      (label, handles) => (label, handles),
    ),
    unsupported,
    labels,
    images,
    image_labels.map2(
      render_attachment.unwrap_or(
        @rabbita.Val::constant({
          identity: "",
          render: default_attachment_renderer,
        }),
      ),
      (labels, renderer) => (labels, renderer),
    ),
    (state, text_labels, unsupported, labels, images, attachment_rendering) => {
      let (image_labels, render_attachment) = attachment_rendering
      let (label, (selection_start, selection_end)) = text_labels
      let (state, copies, folds, picker, mermaid) = state
      let ((labels, todo_label), todo_due_badge) = labels
      let (
        (
          (
            (code_labels, copy_feedback),
            writing,
            wrap_label,
            code_view_labels,
            code_display_options,
          ),
          placeholder,
        ),
        table_chrome,
      ) = labels
      if !supported() {
        @html.div(
          class="blocks-unsupported",
          attrs=@html.Attrs::build().role("status"),
          unsupported,
        )
      } else {
        let snapshot = state.snapshot
        let selection_handles = [
          ("start", selection_start),
          ("end", selection_end),
        ].map(pair => {
          let (handle, caption) = pair
          @html.button(
            type_="button",
            class="blocks-selection-handle",
            attrs=@html.Attrs::build()
              .hidden(true)
              .data_set("selection-handle", handle)
              .aria_label(caption),
            @html.nothing,
          )
        })
        @html.div(class="blocks-editor", [
          @html.div(
            id~,
            class="blocks-surface blocks-flow",
            attrs=@html.Attrs::build()
              .role("textbox")
              .tabindex(0)
              .aria_label(label)
              .aria_multiline("true")
              .aria_readonly(if state.read_only { "true" } else { "false" })
              .contenteditable(
                if native_input_context() && !state.read_only {
                  "plaintext-only"
                } else {
                  "false"
                },
              )
              .data_set(
                "trailing-paragraph",
                snapshot.document.has_trailing_paragraph().to_string(),
              )
              .data_set(
                "only-table",
                match snapshot.document.blocks {
                  [Table(table, _)] => table
                  _ => ""
                },
              )
              .data_set("blocks-editor", id),
            {
              let children = render_blocks(
                id,
                snapshot.document.blocks,
                emit,
                code_labels,
                picker.render,
                state.read_only,
                images,
                image_labels,
                image_action,
                render_attachment,
                (block, label) => {
                  if code_copy_button is Some(render) {
                    (
                      render({
                        block,
                        label,
                        feedback: copy_feedback,
                        source: () => {
                          match session.view().snapshot.document.block(block) {
                            Some(Text(_, kind, runs)) if kind.is_code() =>
                              Some(runs.map(run => run.text).join(""))
                            _ => None
                          }
                        },
                      }),
                      @html.nothing,
                    )
                  } else {
                    builtin_code_copy_view(
                      block,
                      label,
                      copy_feedback,
                      copies,
                      builtin_copy.unwrap().1,
                    )
                  }
                },
                (wrap_label, code_view_labels, code_display_options.render),
                (mermaid, mermaid_picker),
                state.composing,
                table_chrome,
                todo_label,
                todo_due_badge.render,
                folds,
                if state.read_only {
                  ""
                } else {
                  placeholder
                },
                if !state.composing &&
                  snapshot.selection.anchor == snapshot.selection.focus {
                  snapshot.selection.focus.block
                } else {
                  ""
                },
                state.empty_inline_code_points.map(point => {
                  (
                    point,
                    state.empty_inline_code_side is Some(Selected) &&
                    snapshot.selection.focus == point,
                  )
                }),
                snapshot.document
                .quote_paths()
                .get(snapshot.selection.focus.block)
                .unwrap_or([]),
              )
              if !state.read_only {
                children["trailing:"] = @html.div(
                  class="blocks-trailing-area",
                  attrs=@html.Attrs::build()
                    .data_set("trailing-area", "")
                    .data_set("placeholder", writing)
                    .aria_hidden("true"),
                  @html.nothing,
                )
              }
              children
            },
          ),
          @html.div(
            class="blocks-caret",
            attrs=@html.Attrs::build()
              .data_set("blocks-caret", id)
              .aria_hidden("true"),
            @html.nothing,
          ),
          @html.fragment(selection_handles),
        ])
      }
    },
  )
  {
    id,
    clipboard: (action, done) => {
      clipboard_command(
        id, session, action, done, receive_images, clipboard_image,
      )
    },
    grid_clipboard: (raw, files, schedule) => {
      let result = grid_clipboard_request(
        session,
        raw,
        clipboard_image,
        files.iter().to_array(),
        paste_rich_images is Some(_),
        (table, rows, columns, content) => {
          if content.images is Some(sources) && paste_rich_images is Some(paste) {
            schedule(
              paste(TableCells(table, rows, columns), content.fragment, sources),
            )
          } else {
            let fragment = safe_clipboard_fragment(
              content.fragment,
              session.view().snapshot.document,
            )
            session.dispatch(PasteTableCells(table, rows, columns, fragment))
          }
          true
        },
      )
      sync_bridge(id, wire(session.view()))
      result
    },
    copy_grid_fragment: (fragment, done) => {
      write_clipboard_fragment(fragment, done, clipboard_image~)
    },
    paste_grid_content: (table, rows, columns, content) => {
      if content.images is Some(sources) && paste_rich_images is Some(paste) {
        paste(TableCells(table, rows, columns), content.fragment, sources)
      } else {
        let fragment = safe_clipboard_fragment(
          content.fragment,
          session.view().snapshot.document,
        )
        emit(Dispatch(PasteTableCells(table, rows, columns, fragment)))
      }
    },
    paste_choice: (kind, token) => {
      @cmd.custom_cmd(scheduler => {
        if session.choose_paste(token, kind) {
          sync_bridge(id, wire(session.view()))
          scheduler.add(
            @cmd.custom_cmd(
              _ => {
                notify_view_update(id)
                focus_bridge(id)
                reveal_caret(id)
              },
              kind=@cmd.after_render,
            ),
          )
        }
      })
    },
    paste_choice_valid: token => session.paste_choice_valid(token),
    paste_choice_cancel: token => {
      @cmd.custom_cmd(_ => session.cancel_paste_choice(token))
    },
    choose_image,
    images_enabled,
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
    folded_headings: editor_state.map(model => model.1),
    set_heading_fold: emit.map(request => SetHeadingFold(request.0, request.1)),
    dispatch: emit.map(command => Dispatch(command)),
    read: () => session.view().snapshot,
    would_move_block: command => session.would_move_block(command),
    focus: @cmd.custom_cmd(_ => focus_bridge(id), kind=@cmd.after_render),
  }
}

///|
/// Dispatch a toolbar command and restore editor focus without moving selection.
pub fn Editor::command(self : Editor, command : @core.Command) -> @rabbita.Cmd {
  @rabbita.batch([(self.dispatch)(command), self.focus])
}

///|
fn render_run(
  run : @core.Run,
  offset : Int32,
  starts_code~ : Bool,
  ends_code~ : Bool,
) -> @html.Html {
  // LF is a CSS segment break; U+2028 remains the one-unit domain separator.
  // Their identical UTF-16 length keeps DOM range offsets unchanged.
  let mut result = @html.text(run.text.replace_all(old="\u2028", new="\n"))
  for mark in run.marks {
    result = match mark {
      Mention(_) => result // The renderer wraps the full occurrence across formats.
      Bold => @html.strong(result)
      Italic => @html.em(result)
      Underline => @html.span(class="blocks-underline", result)
      Strikethrough => @html.span(class="blocks-strikethrough", result)
      Foreground(color) =>
        @html.span(
          attrs=@html.Attrs::build()
            .data_set("text-color", color.key())
            .style("color", color.css_value()),
          result,
        )
      Background(color) =>
        @html.span(
          attrs=@html.Attrs::build()
            .data_set("background-color", color.key())
            .style("background-color", color.css_value()),
          result,
        )
      Code => {
        let attrs = @html.Attrs::build()
        if starts_code {
          attrs.data_set("inline-code-start", "") |> ignore
        }
        if ends_code {
          attrs.data_set("inline-code-end", "") |> ignore
        }
        @html.code(attrs~, result)
      }
      Math(_) => result
      Link(url) =>
        @html.a(
          href=url,
          target=Blank,
          rel="noopener noreferrer",
          escape=true,
          attrs=@html.Attrs::build()
            .draggable("false")
            .data_set("block-link", offset.to_string()),
          result,
        )
    }
  }
  result
}

///|
fn render_empty_inline_code(offset : Int32, selected : Bool) -> @html.Html {
  let attrs = @html.Attrs::build()
    .data_set("empty-inline-code", offset.to_string())
    .data_set("inline-code-start", "")
    .data_set("inline-code-end", "")
  if selected {
    attrs.data_set("inline-code-selected", "") |> ignore
  }
  @html.code(attrs~, @html.nothing)
}

///|
fn render_inline_math(
  start : Int32,
  end : Int32,
  content : Array[@html.Html],
) -> @html.Html {
  @html.span(
    attrs=@html.Attrs::build()
      .class("blocks-inline-math")
      .data_set("inline-math", "")
      .data_set("math-start", start.to_string())
      .data_set("math-end", end.to_string()),
    [
      @html.span(class="blocks-inline-math-fallback", content),
      @html.span(
        attrs=@html.Attrs::build().data_set("math-render", ""),
        @html.nothing,
      ),
    ],
  )
}

///|
fn render_runs(
  runs : Array[@core.Run],
  empty_inline_codes : Array[(Int32, Bool)],
) -> Array[@html.Html] {
  let spans = @core.mention_spans(runs)
  let code_spans = @core.inline_code_spans(runs)
  let math_spans = @core.inline_math_spans(runs)
  let code_starts = Set::from_array(code_spans.map(span => span.0))
  let code_ends = Set::from_array(code_spans.map(span => span.1))
  fn render_at(run : @core.Run, offset : Int32) -> @html.Html {
    render_run(
      run,
      offset,
      starts_code=code_starts.contains(offset),
      ends_code=code_ends.contains(offset + run.text.length()),
    )
  }
  let output = []
  let mut offset = 0
  let mut run_index = 0
  let mut span_index = 0
  let mut math_index = 0
  let mut empty_index = 0
  fn render_empty_at(offset : Int32) {
    if empty_inline_codes.get(empty_index) is Some((at, selected)) &&
      at == offset {
      output.push(render_empty_inline_code(at, selected))
      empty_index += 1
    }
  }
  while run_index < runs.length() {
    render_empty_at(offset)
    if spans.get(span_index) is Some((left, right, mention)) && offset == left {
      let label = []
      while run_index < runs.length() && offset < right {
        let run = runs[run_index]
        label.push(render_at(run, offset))
        offset += run.text.length()
        run_index += 1
      }
      output.push(
        @html.span(
          class="blocks-mention",
          attrs=@html.Attrs::build()
            .data_set("mention-id", mention.id)
            .data_set("mention-user", mention.user_id),
          label,
        ),
      )
      span_index += 1
    } else if math_spans.get(math_index) is Some((left, right)) &&
      offset == left {
      let source = []
      while run_index < runs.length() && offset < right {
        let run = runs[run_index]
        source.push(render_at(run, offset))
        offset += run.text.length()
        run_index += 1
      }
      output.push(render_inline_math(left, right, source))
      math_index += 1
    } else {
      let run = runs[run_index]
      let mut start = offset
      let end = offset + run.text.length()
      // Normalization can join the prose runs surrounding the removed code.
      while empty_inline_codes.get(empty_index) is Some((at, selected)) &&
            at < end {
        output.push(
          render_at(
            { ..run, text: run.text[start - offset:at - offset].to_owned(), },
            start,
          ),
        )
        output.push(render_empty_inline_code(at, selected))
        empty_index += 1
        start = at
      }
      output.push(
        if start == offset {
          render_at(run, offset)
        } else {
          render_at(
            { ..run, text: run.text[start - offset:].to_owned(), },
            start,
          )
        },
      )
      offset = end
      run_index += 1
    }
  }
  render_empty_at(offset)
  output
}

///|
/// Read the native control at change time, including rapid repeated activation.
extern "js" fn todo_checked(owner : String, block : String) -> Bool =
  #|(owner,block)=>!![...(document.getElementById(owner)?.querySelectorAll('[data-todo-checkbox]')||[])].find(input=>input.dataset.todoCheckbox===block)?.checked

///|
fn render_blocks(
  owner : String,
  blocks : Array[@core.Block],
  emit : @rabbita.Emit[Msg],
  labels : (String, String, String),
  code_language_picker : (CodeLanguagePicker) -> @html.Html,
  read_only : Bool,
  images : Map[String, ImageDisplay],
  image_labels : ImageLabels,
  image_action : (String, String) -> @rabbita.Cmd,
  render_attachment : AttachmentRenderer,
  code_copy : (String, String) -> (@html.Html, @html.Html),
  code_options : (String, CodeViewLabels, (CodeDisplayOptions) -> @html.Html),
  mermaid_options : (MermaidLayout, (MermaidLayoutPicker) -> @html.Html),
  composing : Bool,
  table_chrome : TableChromeLabels,
  todo_label : String,
  todo_due_badge : (String, @core.TodoDue, Bool, Bool) -> @html.Html,
  folds : HeadingFolds,
  paragraph_placeholder : String,
  placeholder_block : String,
  empty_inline_codes : Array[(@core.Point, Bool)],
  selection_path : Array[String],
) -> Map[String, @html.Html] {
  let disabled = read_only || composing
  let language_choices = @core.code_languages.map(value => {
    (value, code_language_name(value, labels.2))
  })
  let output : Map[String, @html.Html] = Map([])
  let mut cursor = 0
  fn content(
    id : String,
    kind : @core.TextKind,
    runs : Array[@core.Run],
    attrs : @html.Attrs,
    foldable : Bool,
  ) -> @html.Html {
    if kind is Image(image) {
      return render_image(id, image, images, image_labels, image_action, attrs)
    }
    if kind is Attachment(attachment) {
      return @html.div(
        attrs=attrs
          .class("blocks-attachment")
          .data_set("block-id", id)
          .data_set("block-atomic", "attachment")
          .contenteditable("false"),
        (render_attachment.render)(id, attachment),
      )
    }
    if kind is MathBlock(source) {
      return @html.div(
        attrs=attrs
          .class("blocks-math-block")
          .data_set("block-id", id)
          .data_set("block-atomic", "math")
          .data_set("display-math", "")
          .contenteditable("false"),
        [
          @html.span(class="blocks-math-fallback", source),
          @html.span(
            attrs=@html.Attrs::build().data_set("math-render", ""),
            @html.nothing,
          ),
        ],
      )
    }
    if kind == Divider {
      return @html.div(
        attrs=attrs
          .class("blocks-divider")
          .data_set("block-id", id)
          .data_set("block-atomic", "divider")
          .role("separator")
          .contenteditable("false"),
        @html.node(
          "hr",
          @html.Attrs::build().aria_hidden("true"),
          @html.nothing,
        ),
      )
    }
    let tag = match kind {
      Paragraph => "p"
      Heading(level) => "h\{level}"
      _ if kind.is_code() => "pre"
      _ => "div"
    }
    let outer = attrs
    let attrs = if kind.is_code() { @html.Attrs::build() } else { attrs }
    let attrs = attrs.data_set("block-id", id)
    let folded = foldable && folds.collapsed.contains(id)
    let attrs = if foldable {
      attrs.data_set(
        "heading-section",
        if folded {
          "collapsed"
        } else {
          "expanded"
        },
      )
    } else {
      attrs
    }
    let codes = empty_inline_codes.filter_map(item => {
      if item.0.block == id {
        Some((item.0.offset, item.1))
      } else {
        None
      }
    })
    codes.sort_by((a, b) => a.0.compare(b.0))
    let empty = codes.is_empty() &&
      @core.Block::Text(id, kind, runs).is_empty_paragraph()
    let attrs = if empty {
      attrs.data_set("empty-paragraph", "")
    } else {
      attrs
    }
    let attrs = if empty &&
      id == placeholder_block &&
      !paragraph_placeholder.is_empty() {
      attrs.data_set("paragraph-placeholder", paragraph_placeholder)
    } else {
      attrs
    }
    let code_display = kind.code_display()
    let attrs = if kind.code_language() is Some(language) {
      attrs
      .class("blocks-code-block")
      .data_set("code-language", language)
      .data_set("word-wrap", code_display.word_wrap.to_string())
      .data_set("bracket-matching", code_display.bracket_matching.to_string())
    } else {
      attrs
    }
    let attrs = if kind.is_list() {
      attrs.data_set("list-depth", kind.list_depth().to_string())
    } else {
      attrs
    }
    let attrs = if kind.is_todo() {
      attrs
      .id("\{owner}-task-\{id}")
      .data_set("todo-content", "")
      .data_set("todo-checked", kind.todo_checked().to_string())
    } else {
      attrs
    }
    let children = if runs.is_empty() && codes.is_empty() {
      [@html.br()]
    } else if kind.is_code() {
      [@html.text(runs.map(run => run.text).join(""))]
    } else {
      render_runs(runs, codes)
    }
    if runs.last() is Some(last) &&
      (
        last.text.has_suffix("\u2028") ||
        (kind.is_code() && last.text.has_suffix("\n"))
      ) {
      children.push(@html.br())
    }
    if foldable {
      children.push(
        heading_fold_button(id, folded, folds.labels, composing, emit),
      )
    }
    let content = @html.node(tag, attrs, children)
    if kind.code_language() is Some(language) {
      let (mermaid, layout_picker) = mermaid_options
      let mode = if language == "mermaid" {
        match mermaid.modes.get(id) {
          Some("source") => "source"
          Some("split") if !read_only => "split"
          _ => "preview"
        }
      } else {
        ""
      }
      let (copy, copy_result) = code_copy(id, labels.1)
      let (wrap_label, code_view_labels, display_options) = code_options
      let filename = kind.code_filename()
      let line_numbers = code_display.line_numbers
      let height = kind.code_height()
      let limited = height.limited
      let body_id = "\{owner}-code-body-\{id}"
      let frame = @html.Attrs::build()
      let frame = match height.pixels {
        Some(pixels) => frame.style("--blocks-code-height", "\{pixels}px")
        _ => frame
      }
      let chrome = [
        @html.div(
          class="blocks-code-controls",
          attrs=@html.Attrs::build().contenteditable("false"),
          [
            @html.div(class="blocks-code-file", [
              code_file_icon(language, filename),
              code_filename_field(
                id,
                filename,
                code_view_labels.filename,
                disabled,
                emit.map(value => CodeFilename(id, value)),
              ),
            ]),
            @html.div(class="blocks-code-actions", [
              if read_only {
                @html.span(
                  class="blocks-code-language",
                  code_language_name(language, labels.2),
                )
              } else {
                code_language_picker({
                  id: "\{owner}-code-language-\{id}",
                  block: id,
                  label: labels.0,
                  value: language,
                  options: language_choices,
                  change: emit.map(value => CodeLanguage(id, value)),
                  disabled,
                })
              },
              copy,
              display_options({
                id: "\{owner}-code-settings-\{id}",
                block: id,
                label: code_view_labels.settings,
                wrap_label,
                line_numbers_label: code_view_labels.line_numbers,
                bracket_matching_label: code_view_labels.bracket_matching,
                height_label: code_view_labels.limit_height,
                wrapped: code_display.word_wrap,
                line_numbers,
                bracket_matching: code_display.bracket_matching,
                height_limited: limited,
                disabled: composing,
                read_only,
                change: option => {
                  match option {
                    "word-wrap" => emit(Dispatch(ToggleCodeWordWrap(id)))
                    "line-numbers" => emit(Dispatch(ToggleCodeLineNumbers(id)))
                    "bracket-matching" =>
                      emit(Dispatch(ToggleCodeBracketMatching(id)))
                    "limit-height" => emit(Dispatch(ToggleCodeHeightLimit(id)))
                    _ => @rabbita.none
                  }
                },
              }),
            ]),
          ],
        ),
        copy_result,
        @html.div(
          id=body_id,
          class="blocks-code-body",
          attrs=@html.Attrs::build()
            .data_set("line-numbers", line_numbers.to_string())
            .data_set("code-scroll", limited.to_string()),
          [
            if line_numbers {
              @html.div(
                class="blocks-code-gutter",
                attrs=@html.Attrs::build()
                  .aria_hidden("true")
                  .contenteditable("false"),
                @html.nothing,
              )
            } else {
              @html.nothing
            },
            content,
          ],
        ),
        if limited {
          code_resize_handle(
            id,
            body_id,
            code_view_labels.resize_height,
            disabled,
          )
        } else {
          @html.nothing
        },
      ]
      @html.div(
        class="blocks-code-container",
        attrs={
          let attrs = outer.data_set("code-height-limited", limited.to_string())
          if mode == "" {
            attrs
          } else {
            attrs.data_set("mermaid-layout", mode)
          }
        },
        [
          @html.div(class="blocks-code-frame", attrs=frame, chrome),
          if mode == "" {
            @html.nothing
          } else {
            let labels = mermaid.labels
            @html.div(
              class="blocks-mermaid-layout",
              attrs=@html.Attrs::build().contenteditable("false"),
              layout_picker({
                id: "\{owner}-mermaid-layout-\{id}",
                label: labels.layout,
                value: mode,
                options: if read_only {
                  [("source", labels.source), ("preview", labels.preview)]
                } else {
                  [
                    ("source", labels.source),
                    ("split", labels.split),
                    ("preview", labels.preview),
                  ]
                },
                disabled: composing,
                change: value => {
                  if value == "preview" && mode == "preview" {
                    @rabbita.none
                  } else {
                    emit(
                      MermaidMode(id, value, value != "preview" && !read_only),
                    )
                  }
                },
              }),
            )
          },
          if mode == "" || mode == "source" {
            @html.nothing
          } else {
            mermaid_preview_panel(
              mermaid.labels,
              mermaid.sizes.get(id),
              emit(MermaidMode(id, "source", true)),
              read_only,
            )
          },
        ],
      )
    } else {
      content
    }
  }
  fn list(
    depth : Int32,
    kind : @core.TextKind,
    attrs : @html.Attrs,
  ) -> @html.Html {
    let items : Map[String, @html.Html] = Map([])
    while cursor < blocks.length() {
      guard blocks[cursor] is Text(id, item_kind, runs) &&
        item_kind.is_list() &&
        item_kind.list_depth() == depth &&
        item_kind.list_family() == kind else {
        break
      }
      cursor += 1
      let checked = item_kind.todo_checked()
      let children = if item_kind.is_todo() && read_only {
        [
          @html.span(
            class="blocks-todo-control blocks-todo-indicator",
            attrs=@html.Attrs::build()
              .contenteditable("false")
              .role("checkbox")
              .aria_checked(checked.to_string())
              .aria_readonly("true")
              .aria_label(todo_label)
              .aria_labelledby("\{owner}-task-\{id}"),
            @html.nothing,
          ),
          content(id, item_kind, runs, @html.Attrs::build(), false),
        ]
      } else if item_kind.is_todo() {
        [
          @html.label(
            class="blocks-todo-control",
            attrs=@html.Attrs::build().contenteditable("false"),
            @html.input(
              input_type=Checkbox,
              checked~,
              class="blocks-todo-checkbox",
              attrs=@html.Attrs::build()
                .aria_disabled(composing.to_string())
                .data_set("todo-checkbox", id)
                .aria_label(todo_label)
                .aria_labelledby(
                  if runs.any(run => !run.text.is_empty()) {
                    "\{owner}-task-\{id}"
                  } else {
                    ""
                  },
                ),
              on_change=_ => {
                emit(Dispatch(SetTodoChecked(id, todo_checked(owner, id))))
              },
            ),
          ),
          content(id, item_kind, runs, @html.Attrs::build(), false),
        ]
      } else {
        [content(id, item_kind, runs, @html.Attrs::build(), false)]
      }
      if item_kind.todo_due() is Some(due) {
        children.push(todo_due_badge(id, due, checked, disabled))
      }
      if blocks.get(cursor) is Some(Quote(key, nested)) &&
        @core.list_content_owner(key) == Some(id) {
        let rendered = render_blocks(
          owner, nested, emit, labels, code_language_picker, read_only, images, image_labels,
          image_action, render_attachment, code_copy, code_options, mermaid_options,
          composing, table_chrome, todo_label, todo_due_badge, folds, paragraph_placeholder,
          placeholder_block, empty_inline_codes, selection_path,
        )
        children.push(
          @html.div(
            class="blocks-list-content blocks-flow",
            attrs=@html.Attrs::build()
              .data_set("list-content", id)
              .data_set(
                "list-content-active",
                selection_path.contains(key).to_string(),
              ),
            rendered,
          ),
        )
        cursor += 1
      }
      while cursor < blocks.length() {
        guard blocks[cursor] is Text(_, child_kind, _) &&
          child_kind.is_list() &&
          child_kind.list_depth() > depth else {
          break
        }
        children.push(
          list(
            child_kind.list_depth(),
            child_kind.list_family(),
            @html.Attrs::build(),
          ),
        )
      }
      items["item:" + id] = @html.node(
        "li",
        if item_kind.is_todo() {
          @html.Attrs::build().class("blocks-todo-item")
        } else {
          @html.Attrs::build()
        },
        children,
      )
    }
    let attrs = attrs
      .data_set("list-style", (depth % 3).to_string())
      .data_set("list-family", if kind.is_todo() { "todo" } else { "text" })
    @html.node(
      if kind == NumberedList {
        "ol"
      } else {
        "ul"
      },
      if kind.is_todo() {
        attrs.role("list")
      } else {
        attrs
      },
      items,
    )
  }
  let mut hidden_by : (String, Int32)? = None
  while cursor < blocks.length() {
    let block = blocks[cursor]
    if hidden_by is Some((_, level)) && block.ends_heading_section(level) {
      hidden_by = None
    }
    let attrs = @html.Attrs::build()
    let attrs = if hidden_by is Some((heading, _)) {
      attrs.hidden(true).data_set("folded-content", heading)
    } else {
      attrs
    }
    match block {
      Text(id, kind, _) if kind.is_list() =>
        output["list:" + id] = list(
          kind.list_depth(),
          kind.list_family(),
          attrs,
        )
      Text(id, kind, runs) => {
        let foldable = kind is Heading(level) &&
          cursor + 1 < blocks.length() &&
          !blocks[cursor + 1].ends_heading_section(level)
        output["block:" + id] = content(id, kind, runs, attrs, foldable)
        if hidden_by is None &&
          foldable &&
          folds.collapsed.contains(id) &&
          kind is Heading(level) {
          hidden_by = Some((id, level))
        }
        cursor += 1
      }
      Table(id, data) => {
        let table_labels = table_chrome.selectors
        let cols : Map[String, @html.Html] = Map([])
        for column in data.columns {
          cols[column.id] = @html.node(
            "col",
            if data.fill_column == Some(column.id) {
              @html.Attrs::build()
              .data_set("fill-column", "true")
              .data_set("table-column", column.id)
            } else {
              @html.Attrs::build()
              .style("width", "\{column.width}px")
              .data_set("table-column", column.id)
            },
            @html.nothing,
          )
        }
        let fixed = data.columns
          .filter(column => data.fill_column != Some(column.id))
          .fold(init=0, (sum, column) => sum + column.width)
        let rows : Map[String, @html.Html] = Map([])
        // The first row also contributes the table's top border.
        let mut estimated_height = 1
        for index, row in data.rows {
          let height = data.row_heights.get(row).unwrap_or(45)
          estimated_height += height
          let cells : Map[String, @html.Html] = Map([])
          for column_index, column in data.columns {
            if !data.cell_visible(row, column.id) {
              continue
            }
            let (row_span, column_span) = data.cell_span(row, column.id)
            let cell = @core.table_cell_id(id, row, column.id)
            let head = (index == 0 && data.header_row) ||
              (column_index == 0 && data.header_column && column_span == 1)
            let attrs = @html.Attrs::build()
              .data_set("table-cell", cell)
              .data_set("cell-row", row)
              .data_set("cell-column", column.id)
              .data_set("cell-rows", row_span.to_string())
              .data_set("cell-columns", column_span.to_string())
              .attribute("rowspan", row_span.to_string())
              .attribute("colspan", column_span.to_string())
              .style(
                "text-align",
                data.cell_alignment(id, row, column.id).css_value(),
              )
              .style(
                "vertical-align",
                data.cell_style(id, row, column.id).vertical.css_value(),
              )
            let attrs = if head {
              attrs.attribute(
                "scope",
                if index == 0 && data.header_row {
                  "col"
                } else {
                  "row"
                },
              )
            } else {
              attrs
            }
            let attrs = if disabled {
              attrs
            } else {
              attrs.tabindex(0).aria_keyshortcuts("Enter Space")
            }
            let rendered = render_blocks(
              owner,
              data.cell(id, row, column.id),
              emit,
              labels,
              code_language_picker,
              read_only,
              images,
              image_labels,
              image_action,
              render_attachment,
              code_copy,
              code_options,
              mermaid_options,
              composing,
              table_chrome,
              todo_label,
              todo_due_badge,
              folds,
              "",
              placeholder_block,
              empty_inline_codes,
              selection_path,
            )
            cells[column.id] = @html.node(
              if head {
                "th"
              } else {
                "td"
              },
              attrs,
              @html.div(class="blocks-table-cell-content blocks-flow", rendered),
            )
          }
          rows[row] = @html.node(
            "tr",
            @html.Attrs::build()
            .data_set("table-row", row)
            .style("height", "\{height}px"),
            cells,
          )
        }
        let width = if data.fill_column is Some(_) {
          "max(100%, \{fixed+80}px)"
        } else {
          "\{fixed}px"
        }
        let tracks : Map[String, @html.Html] = Map([])
        for column in data.columns {
          tracks[column.id] = @html.span(
            attrs=@html.Attrs::build().data_set("column-track", column.id),
            @html.nothing,
          )
        }
        let column_sizes = data.columns
          .map(column => {
            if data.fill_column == Some(column.id) {
              "minmax(80px, 1fr)"
            } else {
              "\{column.width}px"
            }
          })
          .join(" ")
        let attrs = if disabled {
          attrs
        } else {
          attrs.data_set("select-cell-label", table_labels.cell)
        }
        output["table:" + id] = @html.div(
          class="blocks-table",
          attrs=attrs
            .data_set("table-id", id)
            .data_set("block-container", "")
            .style("--blocks-table-estimated-height", "\{estimated_height}px")
            .style("--blocks-table-grid-width", width)
            .style("--blocks-table-columns", column_sizes)
            .aria_label(table_labels.table),
          [
            @html.div(
              class="blocks-table-scroller",
              @html.div(
                class="blocks-table-grid",
                attrs=@html.Attrs::build().data_set(
                  "table-alignment",
                  if data.alignment is Center {
                    "center"
                  } else {
                    "left"
                  },
                ),
                [
                  @html.div(
                    class="blocks-table-column-tracks",
                    attrs=@html.Attrs::build()
                      .aria_hidden("true")
                      .data_set("table-column-tracks", id),
                    tracks,
                  ),
                  if disabled {
                    @html.nothing
                  } else {
                    @html.fragment([
                      table_column_selectors(id, data, table_chrome),
                      table_guide_layer(id),
                    ])
                  },
                  @html.node(
                    "table",
                    @html.Attrs::build()
                    .data_set("table-content", id)
                    .data_set("fixed-width", fixed.to_string())
                    .data_set(
                      "has-fill",
                      (data.fill_column is Some(_)).to_string(),
                    )
                    .data_set(
                      "table-alignment",
                      if data.alignment is Center {
                        "center"
                      } else {
                        "left"
                      },
                    )
                    .style("width", width),
                    [
                      @html.node("colgroup", @html.Attrs::build(), cols),
                      @html.node("tbody", @html.Attrs::build(), rows),
                    ],
                  ),
                ],
              ),
            ),
            if disabled {
              @html.nothing
            } else {
              table_axis_controls(owner, id, data, table_chrome)
            },
          ],
        )
        cursor += 1
      }
      Quote(id, children) => {
        let content = render_blocks(
          owner, children, emit, labels, code_language_picker, read_only, images,
          image_labels, image_action, render_attachment, code_copy, code_options,
          mermaid_options, composing, table_chrome, todo_label, todo_due_badge, folds,
          paragraph_placeholder, placeholder_block, empty_inline_codes, selection_path,
        )
        // Decoration owns a real hit region without adding a document block.
        content["chrome:hover"] = @html.span(
          class="blocks-quote-hover-zone",
          attrs=@html.Attrs::build()
            .data_set("block-hover-zone", id)
            .aria_hidden("true")
            .contenteditable("false"),
          @html.nothing,
        )
        output["quote:" + id] = @html.blockquote(
          class="blocks-flow",
          attrs=attrs.data_set("quote-id", id).data_set("block-container", ""),
          content,
        )
        cursor += 1
      }
    }
  }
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

///|
pub extend InputEvent with FromJson::{from_json}
