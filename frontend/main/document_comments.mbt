///|
#derive(Eq, FromJson, ToJson)
priv struct CommentTarget {
  anchor : String
  focus : String
}

///|
#derive(Eq, FromJson)
priv struct CommentAnchor {
  id : String
  target : CommentTarget
  document_revision : Int32
}

///|
#derive(Eq, FromJson)
priv struct CommentSummary {
  anchors : Array[CommentAnchor]
  unresolved_count : Int32
}

///|
let empty_comment_summary : CommentSummary = {
  anchors: [],
  unresolved_count: 0,
}

///|
#derive(ToJson)
priv struct CommentMarker {
  id : String
  block : String
  start : Int32
  end : Int32
  text : String
}

///|
#derive(Eq, FromJson)
priv struct CommentMessage {
  id : String
  author : String
  text : String
  created_at : String
}

///|
#derive(Eq, FromJson)
priv struct CommentThread {
  id : String
  target : CommentTarget?
  quote : String
  source_url : String?
  document_revision : Int32
  resolved : Bool
  root : CommentMessage
  reply_count : Int32
}

///|
#derive(Eq, FromJson)
priv struct CommentPage {
  threads : Array[CommentThread]
  next : String?
}

///|
#derive(Eq)
priv struct ResolvedComments {
  expanded : Bool
  cursor : String
  page : CommentPage?
  ticket : Int32
  loading : Bool
  load_error : String
}

///|
#derive(Eq, FromJson)
priv struct CommentDetail {
  thread : CommentThread
  replies : Array[CommentMessage]
  next : String?
}

///|
#derive(Eq)
priv struct CommentDraftTarget {
  target : CommentTarget
  quote : String
}

///|
#derive(Eq)
priv enum CommentMode {
  BrowseComments
  ReadThread(String)
  WriteComment
}

///|
priv enum CommentOrigin {
  CommentListRow
  CommentLink
  CommentMarkerClick
}

///|
#derive(Eq)
priv enum CommentReveal {
  FollowDiscussion
  StayAtMarker
  ViewCommentSource
}

///|
#derive(Eq)
priv struct CommentDraft {
  text : String
  request_id : String
}

///|
let empty_comment_draft : CommentDraft = { text: "", request_id: "", }

///|
#derive(Eq)
priv struct NewCommentDraft {
  message : CommentDraft
  target : CommentDraftTarget?
}

///|
#derive(Eq)
priv enum DocumentPanel {
  CommentsPanel
  OutlinePanel
  SharingPanel
}

///|
priv struct DocumentPanelMemory {
  current : @rabbita.Val[DocumentPanel?]
  remember : @rabbita.Emit[DocumentPanel?]
}

///|
fn DocumentPanel::trigger_id(self : DocumentPanel, dialog : String) -> String {
  dialog +
  (match self {
    CommentsPanel => "-trigger"
    OutlinePanel => "-outline-trigger"
    SharingPanel => "-share-trigger"
  })
}

///|
fn DocumentPanel::title_key(self : DocumentPanel) -> String {
  match self {
    CommentsPanel => "comments.title"
    OutlinePanel => "outline.title"
    SharingPanel => "share.action"
  }
}

///|
#derive(Eq)
priv struct Comments {
  open : Bool
  panel : DocumentPanel
  mode : CommentMode
  resolved : ResolvedComments
  cursor : String
  page : CommentPage?
  detail : CommentDetail?
  summary : CommentSummary
  summary_ticket : Int32
  summary_loading : Bool
  ticket : Int32
  loading : Bool
  load_error : String
  posting : Bool
  post_error : String
  new_draft : NewCommentDraft
  reply_drafts : Map[String, CommentDraft]
  pending_link : String?
  jump : Int32
  reveal : CommentReveal
  reveal_behind_drawer : Bool
}

///|
priv enum CommentMsg {
  ToggleDocumentPanel(DocumentPanel, String)
  SelectDocumentPanel(DocumentPanel)
  CloseComments
  CommentsClosed
  NewComment(Bool)
  OpenComment(String, CommentOrigin)
  CommentLinkCleared
  ResolvedCommentsToggled(Bool)
  ResolvedCommentsCursor(String)
  CommentCursor(String)
  CommentList
  RefreshComments
  CommentsLoaded(Int32, Response)
  ResolvedCommentsLoaded(Int32, Response)
  CommentSummaryLoaded(Int32, Response)
  CommentInput(String)
  RemoveCommentTarget
  SubmitComment
  SetCommentResolved(Bool)
  CommentWritten(Response, Bool?)
  JumpToComment
}

///|
fn load_comment_summary(
  state : Comments,
  path : String,
  owner : String,
  emit : @rabbita.Emit[CommentMsg],
) -> (Comments, @rabbita.Cmd) {
  let ticket = state.summary_ticket + 1
  (
    { ..state, summary_ticket: ticket, summary_loading: true, },
    request(
      path + "?anchors=1&summary=1",
      "GET",
      Json::null(),
      emit.map(response => CommentSummaryLoaded(ticket, response)),
      owner~,
    ),
  )
}

///|
fn load_comments(
  state : Comments,
  path : String,
  owner : String,
  emit : @rabbita.Emit[CommentMsg],
) -> (Comments, @rabbita.Cmd) {
  let cursor = if state.cursor.is_empty() { "0" } else { encoded(state.cursor) }
  let url = match state.mode {
    BrowseComments => path + "?resolved=0&before=" + cursor
    ReadThread(id) => path + "/" + encoded(id) + "?before=" + cursor
    WriteComment => return (state, @rabbita.none)
  }
  let ticket = state.ticket + 1
  (
    { ..state, ticket, loading: true, },
    request(
      url,
      "GET",
      Json::null(),
      emit.map(response => CommentsLoaded(ticket, response)),
      owner~,
    ),
  )
}

///|
fn load_resolved_comments(
  state : Comments,
  path : String,
  owner : String,
  emit : @rabbita.Emit[CommentMsg],
) -> (Comments, @rabbita.Cmd) {
  let resolved = state.resolved
  guard state.comments_open() &&
    state.mode is BrowseComments &&
    resolved.expanded else {
    return (state, @rabbita.none)
  }
  let cursor = if resolved.cursor.is_empty() {
    "0"
  } else {
    encoded(resolved.cursor)
  }
  let ticket = resolved.ticket + 1
  (
    { ..state, resolved: { ..resolved, ticket, loading: true, }, },
    request(
      path + "?resolved=1&before=" + cursor,
      "GET",
      Json::null(),
      emit.map(response => ResolvedCommentsLoaded(ticket, response)),
      owner~,
    ),
  )
}

///|
fn refresh_comment_panel(
  state : Comments,
  path : String,
  owner : String,
  emit : @rabbita.Emit[CommentMsg],
) -> (Comments, @rabbita.Cmd) {
  let (next, active) = if state.loading {
    (state, @rabbita.none)
  } else {
    load_comments(state, path, owner, emit)
  }
  let (next, resolved) = if next.resolved.loading {
    (next, @rabbita.none)
  } else {
    load_resolved_comments(next, path, owner, emit)
  }
  (next, @rabbita.batch([active, resolved]))
}

///|
fn Comments::switch_to(self : Comments, mode : CommentMode) -> Comments {
  {
    ..self,
    mode,
    cursor: "",
    page: None,
    detail: None,
    ticket: self.ticket + 1,
    loading: false,
    load_error: "",
    post_error: "",
    reveal: FollowDiscussion,
    reveal_behind_drawer: false,
  }
}

///|
fn Comments::comments_open(self : Comments) -> Bool {
  self.open && self.panel is CommentsPanel
}

///|
fn Comments::active_draft(self : Comments) -> CommentDraft {
  match self.mode {
    WriteComment => self.new_draft.message
    ReadThread(id) => self.reply_drafts.get(id).unwrap_or(empty_comment_draft)
    BrowseComments => empty_comment_draft
  }
}

///|
fn Comments::with_draft(self : Comments, draft : CommentDraft) -> Comments {
  match self.mode {
    WriteComment =>
      { ..self, new_draft: { ..self.new_draft, message: draft, }, }
    ReadThread(id) => {
      let reply_drafts = self.reply_drafts.copy()
      if draft.text.is_empty() {
        reply_drafts.remove(id)
      } else {
        reply_drafts[id] = draft
      }
      { ..self, reply_drafts, }
    }
    BrowseComments => self
  }
}

///|
fn CommentTarget::resolve(
  self : CommentTarget,
  resolve : (Bytes, Bytes) -> @collab.TextRange?,
) -> @collab.TextRange? {
  resolve(@base64.decode(self.anchor), @base64.decode(self.focus)) catch {
    _ => None
  }
}

///|
fn capture_comment_target(
  editor : @browser.Editor,
  session : @collab.Session,
) -> CommentDraftTarget? {
  let { document, selection, .. } = (editor.read)()
  guard selection.anchor.block == selection.focus.block &&
    selection.anchor.offset != selection.focus.offset &&
    document.block(selection.anchor.block) is Some(Text(_, kind, _)) &&
    !kind.is_atomic() &&
    !session.view().composing else {
    return None
  }
  let (a, b) = (editor.capture)(
    document.offset_of(selection.anchor),
    document.offset_of(selection.focus),
  )
  guard session.resolve_text_range(a, b) is Some(range) else { return None }
  let quote = StringBuilder()
  for count, char in range.text.iter() {
    if count == 240 {
      quote.write_char('…')
      break
    }
    quote.write_char(char)
  }
  Some({
    target: { anchor: @base64.encode(a[:]), focus: @base64.encode(b[:]), },
    quote: quote.to_string(),
  })
}

///|
fn comment_target_status(
  target : CommentDraftTarget?,
  live : LiveView,
  composing : Bool,
  has_range : (CommentTarget) -> Bool,
) -> String {
  guard target is Some(target) else { return "" }
  if live.connection != "connected" ||
    live.dirty ||
    live.busy ||
    !live.error.is_empty() ||
    composing {
    "comments.waitingForSave"
  } else if !has_range(target.target) {
    "comments.targetUnavailable"
  } else {
    ""
  }
}

///|
fn update_comments(
  state : Comments,
  live : LiveView,
  msg : CommentMsg,
  emit : @rabbita.Emit[CommentMsg],
  path : String,
  owner : String,
  editor : @browser.Editor,
  session : @collab.Session,
  can_edit : Bool,
  refresh_sharing : @rabbita.Cmd,
  expired : @rabbita.Cmd,
) -> (Comments, @rabbita.Cmd) {
  let dialog = editor.id + "-comments"
  match msg {
    ToggleDocumentPanel(panel, _) if state.open && state.panel == panel =>
      (state, emit(CloseComments))
    SelectDocumentPanel(panel) if !state.open || state.panel == panel =>
      (state, @rabbita.none)
    ToggleDocumentPanel(panel, _) | SelectDocumentPanel(panel) => {
      let (next, open) = if msg is ToggleDocumentPanel(_, opener) {
        (
          {
            ..state,
            open: true,
            panel,
            reveal: FollowDiscussion,
            reveal_behind_drawer: false,
          },
          change_comments_dialog(dialog, true, opener~),
        )
      } else {
        ({ ..state, panel, }, @rabbita.none)
      }
      let (next, load) = match panel {
        CommentsPanel => refresh_comment_panel(next, path, owner, emit)
        OutlinePanel => (next, @rabbita.none)
        SharingPanel => (next, refresh_sharing)
      }
      (next, @rabbita.batch([load, open]))
    }
    CloseComments =>
      (
        {
          ..state,
          open: false,
          pending_link: None,
          reveal: FollowDiscussion,
          reveal_behind_drawer: false,
        },
        change_comments_dialog(dialog, false),
      )
    CommentsClosed if state.open =>
      (
        {
          ..state,
          open: false,
          pending_link: None,
          reveal: FollowDiscussion,
          reveal_behind_drawer: false,
        },
        @rabbita.none,
      )
    NewComment(range) if can_edit && !state.posting => {
      let next = state.switch_to(WriteComment)
      if !state.new_draft.message.text.trim().is_empty() {
        return (
          { ..next, open: true, panel: CommentsPanel, },
          change_comments_dialog(dialog, true, compose=true),
        )
      }
      let target = if range {
        capture_comment_target(editor, session)
      } else {
        None
      }
      if range && target is None {
        return (state, @rabbita.none)
      }
      (
        {
          ..next,
          open: true,
          panel: CommentsPanel,
          new_draft: { message: empty_comment_draft, target, },
        },
        change_comments_dialog(dialog, true, compose=true),
      )
    }
    OpenComment(id, CommentLink) if state.posting =>
      ({ ..state, pending_link: Some(id), }, @rabbita.none)
    OpenComment(id, CommentMarkerClick) if state.comments_open() &&
      state.mode == ReadThread(id) => (state, @rabbita.none)
    OpenComment(id, origin) if !state.posting => {
      let (next, load) = load_comments(
        {
          ..state.switch_to(ReadThread(id)),
          open: true,
          panel: CommentsPanel,
          jump: state.jump + 1,
          reveal: if origin is CommentMarkerClick {
            StayAtMarker
          } else {
            FollowDiscussion
          },
        },
        path,
        owner,
        emit,
      )
      let command = match origin {
        CommentListRow => focus_comment_heading(dialog, "thread")
        CommentLink => change_comments_dialog(dialog, true)
        CommentMarkerClick =>
          change_comments_dialog(dialog, true, from_marker=true)
      }
      (next, @rabbita.batch([load, command]))
    }
    CommentLinkCleared => ({ ..state, pending_link: None, }, @rabbita.none)
    ResolvedCommentsToggled(expanded) if state.resolved.expanded != expanded => {
      let resolved = {
        ..state.resolved,
        expanded,
        ticket: state.resolved.ticket + 1,
        loading: false,
      }
      load_resolved_comments({ ..state, resolved, }, path, owner, emit)
    }
    ResolvedCommentsCursor(cursor) if !state.resolved.loading => {
      let resolved = { ..state.resolved, cursor, page: None, load_error: "", }
      load_resolved_comments({ ..state, resolved, }, path, owner, emit)
    }
    CommentList if !state.posting => {
      let (next, load) = refresh_comment_panel(
        state.switch_to(BrowseComments),
        path,
        owner,
        emit,
      )
      (next, @rabbita.batch([load, focus_comment_heading(dialog, "title")]))
    }
    CommentCursor(cursor) if !state.loading && !state.posting =>
      load_comments(
        { ..state, cursor, page: None, detail: None, },
        path,
        owner,
        emit,
      )
    RefreshComments if !state.posting && comments_visible() => {
      let (next, summary) = if state.summary_loading {
        (state, @rabbita.none)
      } else {
        load_comment_summary(state, path, owner, emit)
      }
      if state.comments_open() {
        let (next, panel) = refresh_comment_panel(next, path, owner, emit)
        (next, @rabbita.batch([summary, panel]))
      } else {
        (next, summary)
      }
    }
    CommentSummaryLoaded(ticket, response) if ticket == state.summary_ticket => {
      let next = { ..state, summary_loading: false, }
      match response.status {
        401 => ({ ..next, summary: empty_comment_summary, }, expired)
        403 | 404 =>
          ({ ..next, summary: empty_comment_summary, }, @rabbita.none)
        200 => {
          let summary : CommentSummary = try {
            match response.data {
              // Earlier servers return the anchors array without a count.
              Array(_) =>
                {
                  anchors: @json.from_json(response.data),
                  unresolved_count: 0,
                }
              _ => @json.from_json(response.data)
            }
          } catch {
            _ => state.summary
          }
          ({ ..next, summary, }, @rabbita.none)
        }
        _ => (next, @rabbita.none)
      }
    }
    ResolvedCommentsLoaded(ticket, response) if ticket == state.resolved.ticket => {
      let resolved = { ..state.resolved, loading: false, }
      let (resolved, command) = match response.status {
        200 =>
          (
            {
              ..resolved,
              page: Some(@json.from_json(response.data)),
              load_error: "",
            } catch {
              _ => { ..resolved, load_error: "comments.loadFailed", }
            },
            @rabbita.none,
          )
        401 => ({ ..resolved, page: None, }, expired)
        403 | 404 =>
          (
            { ..resolved, page: None, load_error: "comments.unavailable", },
            @rabbita.none,
          )
        _ => ({ ..resolved, load_error: "comments.loadFailed", }, @rabbita.none)
      }
      ({ ..state, resolved, }, command)
    }
    CommentsLoaded(ticket, response) if ticket == state.ticket => {
      let next = { ..state, loading: false, }
      if response.status == 401 {
        return ({ ..next, page: None, detail: None, }, expired)
      }
      if response.status == 200 {
        let loaded = try {
          match state.mode {
            BrowseComments =>
              {
                ..next,
                page: Some(@json.from_json(response.data)),
                load_error: "",
              }
            ReadThread(_) =>
              {
                ..next,
                detail: Some(@json.from_json(response.data)),
                load_error: "",
              }
            WriteComment => next
          }
        } catch {
          _ => { ..next, load_error: "comments.loadFailed", }
        }
        return (loaded, @rabbita.none)
      }
      (
        if response.status == 404 || response.status == 403 {
          {
            ..next,
            page: None,
            detail: None,
            load_error: "comments.unavailable",
          }
        } else {
          { ..next, load_error: "comments.loadFailed", }
        },
        @rabbita.none,
      )
    }
    CommentInput(text) if !state.posting => {
      let draft = state.active_draft()
      let next = if draft.text == text {
        state
      } else {
        state.with_draft({ text, request_id: "", })
      }
      ({ ..next, post_error: "", }, @rabbita.none)
    }
    RemoveCommentTarget if !state.posting && state.mode is WriteComment =>
      (
        {
          ..state,
          new_draft: {
            target: None,
            message: { ..state.new_draft.message, request_id: "", },
          },
          post_error: "",
        },
        focus_comment_heading(dialog, "input"),
      )
    SubmitComment if can_edit && !state.posting => {
      let draft = state.active_draft()
      guard !draft.text.trim().is_empty() else { return (state, @rabbita.none) }
      let request_id = if draft.request_id.is_empty() {
        document_request_id()
      } else {
        draft.request_id
      }
      let payload : Map[String, Json] = {
        "text": Json(draft.text),
        "request_id": Json(request_id),
      }
      let url = match state.mode {
        WriteComment => {
          let target = state.new_draft.target
          if draft.request_id.is_empty() {
            let status = comment_target_status(
              target,
              live,
              session.view().composing,
              target => {
                target.resolve((a, b) => session.resolve_text_range(a, b))
                is Some(_)
              },
            )
            if !status.is_empty() {
              return ({ ..state, post_error: status, }, @rabbita.none)
            }
          }
          if target is Some(target) {
            payload["target"] = @json.to_json(target.target)
          }
          path
        }
        ReadThread(id) if state.detail
          is Some({ thread: { resolved: false, .. }, .. }) =>
          path + "/" + encoded(id) + "/replies"
        _ => return (state, @rabbita.none)
      }
      (
        {
          ..state.with_draft({ ..draft, request_id, }),
          posting: true,
          post_error: "",
        },
        request(
          url,
          "POST",
          Json::object(payload),
          emit.map(response => CommentWritten(response, None)),
          owner~,
        ),
      )
    }
    SetCommentResolved(resolved) if can_edit &&
      !state.posting &&
      state.mode is ReadThread(id) =>
      (
        { ..state, posting: true, post_error: "", },
        request(
          path + "/" + encoded(id),
          "PUT",
          { "resolved": Json(resolved) },
          emit.map(response => CommentWritten(response, Some(resolved))),
          owner~,
        ),
      )
    CommentWritten(response, resolved) if state.posting => {
      let next = { ..state, posting: false, pending_link: None, }
      let (next, summary) = if (
          response.status == 201 && state.mode is WriteComment
        ) ||
        (response.status == 204 && resolved is Some(_)) {
        load_comment_summary(next, path, owner, emit)
      } else {
        (next, @rabbita.none)
      }
      let (next, command) = finish_comment_write(
        next, response, resolved, path, owner, emit, dialog, expired,
      )
      if state.pending_link is Some(id) && response.status != 401 {
        (
          next,
          @rabbita.batch([summary, command, emit(OpenComment(id, CommentLink))]),
        )
      } else {
        (next, @rabbita.batch([summary, command]))
      }
    }
    JumpToComment => {
      let mobile = comments_compact()
      (
        {
          ..state,
          open: !mobile,
          panel: CommentsPanel,
          jump: state.jump + 1,
          reveal: ViewCommentSource,
          reveal_behind_drawer: mobile,
        },
        if mobile {
          change_comments_dialog(dialog, false)
        } else {
          @rabbita.none
        },
      )
    }
    _ => (state, @rabbita.none)
  }
}

///|
fn finish_comment_write(
  state : Comments,
  response : Response,
  resolved : Bool?,
  path : String,
  owner : String,
  emit : @rabbita.Emit[CommentMsg],
  dialog : String,
  expired : @rabbita.Cmd,
) -> (Comments, @rabbita.Cmd) {
  if response.status == 401 {
    return (state, expired)
  }
  if response.status == 201 && response.data is { "id": String(id), .. } {
    let next = state.with_draft(empty_comment_draft)
    let next = match state.mode {
      WriteComment =>
        {
          ..next.switch_to(ReadThread(id)),
          new_draft: { message: empty_comment_draft, target: None, },
          jump: state.jump + 1,
        }
      ReadThread(_) => { ..next, cursor: "", load_error: "", }
      BrowseComments => next
    }
    let (next, load) = load_comments(next, path, owner, emit)
    let focus = if state.mode is WriteComment && state.comments_open() {
      focus_comment_heading(dialog, "thread")
    } else {
      @rabbita.none
    }
    return (next, @rabbita.batch([load, focus]))
  }
  if response.status == 204 && resolved is Some(resolved) {
    let detail = state.detail.map(detail => {
      ..detail,
      thread: { ..detail.thread, resolved, },
    })
    let summary = if resolved && state.mode is ReadThread(id) {
      {
        ..state.summary,
        anchors: state.summary.anchors.filter(anchor => anchor.id != id),
      }
    } else {
      state.summary
    }
    return load_comments(
      { ..state, detail, summary, reveal: StayAtMarker, },
      path,
      owner,
      emit,
    )
  }
  let error = match response.data {
    { "error": String("account.invalid.commentAnchor"), .. } =>
      "comments.targetUnavailable"
    _ =>
      if response.status == 409 {
        "comments.conflict"
      } else {
        "comments.postFailed"
      }
  }
  let next = if error == "comments.targetUnavailable" {
    let draft = state.active_draft()
    state.with_draft({ ..draft, request_id: "", })
  } else {
    state
  }
  let next = { ..next, post_error: error, }
  if response.status == 409 || response.status == 404 || response.status == 403 {
    load_comments(next, path, owner, emit)
  } else {
    (next, @rabbita.none)
  }
}

///|
fn document_panel_component(
  data : DocumentData,
  editor : @browser.Editor,
  session : @collab.Session,
  live : @rabbita.Val[LiveView],
  language : @rabbita.Val[String],
  owner : String,
  link : @rabbita.Val[(String, Int32)],
  expired : @rabbita.Cmd,
  memory : DocumentPanelMemory,
) -> (
  @rabbita.Val[@html.Html],
  @rabbita.Val[Array[@html.Html]],
  @rabbita.Val[@html.Html],
  @rabbita.Emit[Unit],
) {
  let id = editor.id + "-comments"
  let path = "/api/documents/\{encoded(data.document.id)}/comments"
  let can_edit = data.can_edit()
  let can_share = data.access is Some({ can_share: true, .. })
  let (share, refresh_sharing) = if can_share {
    document_share_component(data.document.id, owner, language, id)
  } else {
    (@rabbita.Val::constant(nothing), @rabbita.none)
  }
  let (state, emit) = @rabbita.create_state_with_input(
    input=live.map3(link, memory.current, (live, link, panel) => {
      (live, link, panel)
    }),
    init=(emit, input) => {
      let remembered = if comments_compact() { None } else { input.2 }
      let panel = match remembered {
        Some(SharingPanel) if !can_share => OutlinePanel
        Some(panel) => panel
        None => CommentsPanel
      }
      let open = remembered is Some(_)
      let preferred = if open { Some(panel) } else { None }
      let remember = if preferred != input.2 {
        (memory.remember)(preferred)
      } else {
        @rabbita.none
      }
      let state = {
        open,
        panel,
        mode: BrowseComments,
        resolved: {
          expanded: false,
          cursor: "",
          page: None,
          ticket: 0,
          loading: false,
          load_error: "",
        },
        cursor: "",
        page: None,
        detail: None,
        summary: empty_comment_summary,
        summary_ticket: 0,
        summary_loading: false,
        ticket: 0,
        loading: false,
        load_error: "",
        posting: false,
        post_error: "",
        new_draft: { message: empty_comment_draft, target: None, },
        reply_drafts: {},
        pending_link: None,
        jump: 0,
        reveal: FollowDiscussion,
        reveal_behind_drawer: false,
      }
      let (state, summary) = if comments_visible() {
        load_comment_summary(state, path, owner, emit)
      } else {
        (state, @rabbita.none)
      }
      if !state.open {
        return (state, @rabbita.batch([summary, remember]))
      }
      let (state, load) = match panel {
        CommentsPanel => refresh_comment_panel(state, path, owner, emit)
        OutlinePanel => (state, @rabbita.none)
        SharingPanel => (state, refresh_sharing)
      }
      (
        state,
        @rabbita.batch([
          summary,
          load,
          remember,
          change_comments_dialog(id, true, take_focus=false, restore=true),
        ]),
      )
    },
    update=(state, input, msg, emit) => {
      let (next, command) = update_comments(
        state,
        input.0,
        msg,
        emit,
        path,
        owner,
        editor,
        session,
        can_edit,
        refresh_sharing,
        expired,
      )
      let remember = if state.open && !next.open {
        (memory.remember)(None)
      } else if next.open &&
        (!state.open || state.panel != next.panel) &&
        !comments_compact() {
        (memory.remember)(Some(next.panel))
      } else {
        @rabbita.none
      }
      (next, @rabbita.batch([command, remember]))
    },
    subscriptions=(_, input, emit) => {
      let (live, (target, activation), _) = input
      @sub.batch([
        @sub.every(5000, emit(RefreshComments)),
        @sub.custom_sub(
          id,
          Local,
          CommentsBinding(id, editor.id, emit),
          @sub.SubLoader(load_comments_binding),
        ),
        comment_signal(
          "\{id}:link:\{target}:\{activation}",
          if target.is_empty() {
            CommentLinkCleared
          } else {
            OpenComment(target, CommentLink)
          },
          emit,
        ),
        if live.connection == "connected" {
          comment_signal(id + ":connected", RefreshComments, emit)
        } else {
          @sub.none
        },
      ])
    },
  )
  let active_panel = state.map(state => {
    if state.open {
      Some(state.panel)
    } else {
      None
    }
  })
  let triggers = active_panel.view2(language, (active, language) => {
    div(class="document-panel-triggers", [
      document_panel_trigger(id, active, OutlinePanel, language, emit),
      document_panel_trigger(id, active, CommentsPanel, language, emit),
      if can_share {
        document_panel_trigger(id, active, SharingPanel, language, emit)
      } else {
        nothing
      },
    ])
  })
  let compact_actions = active_panel.map2(language, (active, language) => {
    let panels = [OutlinePanel, CommentsPanel]
    if can_share {
      panels.push(SharingPanel)
    }
    panels.map(panel => {
      document_panel_trigger(id, active, panel, language, emit, compact=true)
    })
  })
  let outline = document_outline_component(
    editor,
    language,
    state.map(state => state.panel is OutlinePanel),
  )
  let modal_toasts = state
    .map(state => state.open && can_share)
    .switch_by(
      open => {
        if open {
          @toast.view(toast_labels(language), scope=id)
        } else {
          @rabbita.Val::constant(nothing)
        }
      },
      by=open => open.to_string(),
    )
  let share_and_toasts = share.map2(modal_toasts, (share, toasts) => {
    (share, toasts)
  })
  let revision = live.map(live => live.revision)
  let document_projection = editor.state.map(view => {
    (view.snapshot.document, view.composing)
  })
  let composing = document_projection.map(projection => projection.1)
  let marker_json = state
    .map(state => state.summary.anchors)
    .map3(revision, document_projection, (anchors, revision, projection) => {
      let (_, composing) = projection
      if anchors.is_empty() || composing {
        return "[]"
      }
      let resolve = session.text_range_resolver()
      let markers = anchors
        .iter()
        .filter_map(anchor => {
          guard revision >= anchor.document_revision else { return None }
          anchor.target
          .resolve(resolve)
          .map(range => CommentMarker::{
            id: anchor.id,
            block: range.block,
            start: range.start,
            end: range.end,
            text: range.text,
          })
        })
        .to_array()
      @json.to_json(markers).stringify()
    })
  let range_target = state.map(state => {
    guard state.comments_open() || (state.reveal_behind_drawer && !state.open) else {
      return None
    }
    match state.mode {
      WriteComment => state.new_draft.target.map(draft => (draft.target, 0))
      ReadThread(_) if state.detail is Some({ thread, .. }) =>
        thread.target.map(target => (target, thread.document_revision))
      _ => None
    }
  })
  // Sticky positions need the document projection, even when the draft only
  // edits its message. Keep that work outside the draft-dependent view.
  let range = range_target.map3(revision, document_projection, (
    target,
    revision,
    projection,
  ) => {
    guard target is Some((target, minimum_revision)) &&
      revision >= minimum_revision &&
      !projection.1 else {
      return None
    }
    target
    .resolve((a, b) => session.resolve_text_range(a, b))
    .map(range => (range.block, range.start, range.end, range.text))
  })
  let reveal = state.map(state => {
    let hidden = state.mode is ReadThread(_) &&
      state.detail is Some({ thread: { resolved: true, .. }, .. }) &&
      state.reveal != ViewCommentSource
    let jump = if state.mode is ReadThread(_) &&
      state.reveal != StayAtMarker &&
      (!state.open || !comments_compact()) {
      state.jump
    } else {
      0
    }
    (hidden, jump)
  })
  let annotations = marker_json.map3(range, reveal, (markers, range, reveal) => {
    paint_comment_markers(editor.id, markers)
    let (hidden, jump) = reveal
    if !hidden && range is Some((block, start, end, text)) {
      paint_comment_range(editor.id, block, start, end, text, jump)
    } else {
      paint_comment_range(editor.id, "", 0, 0, "", 0)
    }
  })
  let panel = state.view8(
    language,
    live,
    composing,
    range,
    annotations,
    outline,
    share_and_toasts,
    (state, language, live, composing, range, _, outline, share_and_toasts) => {
      let (share, toasts) = share_and_toasts
      document_panel_view(
        state,
        id,
        language,
        outline,
        share,
        toasts,
        can_edit,
        can_share,
        live,
        comment_target_status(state.new_draft.target, live, composing, _ => {
          range is Some(_)
        }),
        range is Some(_),
        emit,
      )
    },
  )
  (triggers, compact_actions, panel, emit.map(_ => NewComment(true)))
}
