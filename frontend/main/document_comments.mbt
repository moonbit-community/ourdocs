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
  resolved_count : Int32?
  activity : Map[String, CommentThreadActivity]?
}

///|
#derive(Eq, FromJson)
priv struct CommentThreadActivity {
  resolved : Bool
  reply_count : Int32
}

///|
let empty_comment_summary : CommentSummary = {
  anchors: [],
  unresolved_count: 0,
  resolved_count: None,
  activity: None,
}

///|
#derive(Eq, ToJson)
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
  author_id : String?
  text : String
  created_at : String
}

///|
#derive(Eq, FromJson)
priv struct CommentThread {
  id : String
  target : CommentTarget?
  quote : String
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
  saved_reply_request : String?
}

///|
#derive(Eq)
priv struct CommentCard {
  detail : CommentDetail?
  cursor : String
  ticket : Int32
  loading : Bool
  error : String
}

///|
let empty_comment_card : CommentCard = {
  detail: None,
  cursor: "",
  ticket: 0,
  loading: false,
  error: "",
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
  CommentListRow(Bool)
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
  document : @core.Document
  request_id : String
  resolve_requested : Bool
}

///|
let empty_comment_draft : CommentDraft = {
  text: "",
  document: @core.Document::empty(),
  request_id: "",
  resolve_requested: false,
}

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
fn document_panel_memory(owner : String) -> DocumentPanelMemory {
  let (current, remember) = @rabbita.create_state_with_init(
    init=_ => {
      let panel = match load_document_panel(owner) {
        "comments" => Some(CommentsPanel)
        "outline" => Some(OutlinePanel)
        "sharing" => Some(SharingPanel)
        _ => None
      }
      (panel, @rabbita.none)
    },
    update=(current, panel, _) => {
      if current == panel {
        return (current, @rabbita.none)
      }
      let value = match panel {
        Some(CommentsPanel) => "comments"
        Some(OutlinePanel) => "outline"
        Some(SharingPanel) => "sharing"
        None => ""
      }
      (
        panel,
        @cmd.custom_cmd(
          _ => store_document_panel(owner, value),
          kind=@cmd.after_render,
        ),
      )
    },
  )
  { current, remember, }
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
  cards : Map[String, CommentCard]
  visible_threads : Array[String]
  collapsed_threads : Set[String]
  animated_threads : Set[String]
  replying : Bool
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
  composer_revision : Int32
  pending_link : String?
  jump : Int32
  reveal : CommentReveal
  hovered_quote : CommentAnchor?
}

///|
priv enum CommentMsg {
  ToggleDocumentPanel(DocumentPanel, String)
  SelectDocumentPanel(DocumentPanel)
  CloseComments
  NewComment(Bool)
  OpenComment(String, CommentOrigin)
  CommentLinkCleared
  ResolvedCommentsToggled(Bool)
  ResolvedCommentsCursor(String)
  CommentCursor(String)
  CommentCardCursor(String, String)
  CommentCardLoaded(String, Int32, Response)
  VisibleCommentsChanged(Array[String], Bool)
  ReplyToComment(String)
  ReplyComposerBlurred(String)
  CloseCommentReply
  CloseCommentCard(String)
  CloseNewComment
  RefreshComments
  CommentsLoaded(Int32, Response)
  ResolvedCommentsLoaded(Int32, Response)
  CommentSummaryLoaded(Int32, Response)
  CommentInput(String, @core.Document)
  RemoveCommentTarget
  SubmitComment(Bool)
  SetCommentResolved(String, Bool)
  CommentWritten(Response, Bool?)
  PreviewCommentQuote(CommentAnchor)
  ClearCommentQuote(String)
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
  let ticket = state.ticket + 1
  (
    { ..state, ticket, loading: true, },
    request(
      path + "?resolved=0&before=" + cursor,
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
    (
      resolved.expanded ||
      (state.summary.resolved_count is None && !state.summary_loading)
    ) else {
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
fn Comments::selected(self : Comments) -> String? {
  match self.mode {
    ReadThread(id) => Some(id)
    _ => None
  }
}

///|
fn Comments::allow_expansion(self : Comments, id : String) -> Comments {
  if !self.collapsed_threads.contains(id) {
    return self
  }
  let collapsed_threads = self.collapsed_threads.copy()
  collapsed_threads.remove(id)
  { ..self, collapsed_threads, }
}

///|
fn Comments::card(self : Comments, id : String) -> CommentCard {
  self.cards.get(id).unwrap_or(empty_comment_card)
}

///|
fn Comments::thread_resolved(self : Comments, id : String) -> Bool {
  if self.card(id).detail is Some(detail) {
    detail.thread.resolved
  } else if self.summary.activity.bind(activity => activity.get(id))
    is Some(activity) {
    activity.resolved
  } else {
    self.resolved.page is Some(page) &&
    page.threads.iter().any(thread => thread.id == id)
  }
}

///|
fn Comments::set_card(
  self : Comments,
  id : String,
  card : CommentCard,
) -> Comments {
  let cards = self.cards.copy()
  cards[id] = card
  { ..self, cards, }
}

///|
fn Comments::resolve_request(self : Comments, id : String) -> String? {
  guard !self.posting &&
    self.reply_drafts.get(id) is Some(draft) &&
    draft.resolve_requested &&
    !draft.request_id.is_empty() else {
    return None
  }
  Some(draft.request_id)
}

///|
fn load_comment_card(
  state : Comments,
  id : String,
  path : String,
  owner : String,
  emit : @rabbita.Emit[CommentMsg],
  cursor~ : String = state.card(id).cursor,
  refresh~ : Bool = false,
) -> (Comments, @rabbita.Cmd) {
  let card = state.card(id)
  if !refresh &&
    (card.loading || card.detail is Some(_) || !card.error.is_empty()) {
    return (state, @rabbita.none)
  }
  let ticket = card.ticket + 1
  let before = if cursor.is_empty() { "0" } else { encoded(cursor) }
  let reply_request = state
    .resolve_request(id)
    .map(key => "&reply_request=" + encoded(key))
    .unwrap_or("")
  (
    state.set_card(id, { ..card, cursor, ticket, loading: true, error: "", }),
    request(
      path + "/" + encoded(id) + "?before=" + before + reply_request,
      "GET",
      Json::null(),
      emit.map(response => CommentCardLoaded(id, ticket, response)),
      owner~,
    ),
  )
}

///|
fn load_expanded_comments(
  state : Comments,
  path : String,
  owner : String,
  emit : @rabbita.Emit[CommentMsg],
  refresh~ : Bool = false,
) -> (Comments, @rabbita.Cmd) {
  if !state.comments_open() {
    return (state, @rabbita.none)
  }
  let ids = state.visible_threads.filter(id => {
    !state.collapsed_threads.contains(id)
  })
  if state.selected() is Some(id) && !ids.contains(id) {
    ids.push(id)
  }
  let mut next = state
  let commands = []
  for id in ids {
    let card = next.card(id)
    let refresh = refresh &&
      (
        state.resolve_request(id) is Some(_) ||
        (match (state.summary.activity, card.detail) {
          (Some(activity), Some(detail)) =>
            match activity.get(id) {
              Some(activity) =>
                activity.reply_count != detail.thread.reply_count ||
                activity.resolved != detail.thread.resolved
              None => true
            }
          _ => true
        })
      )
    if !card.loading {
      let (loaded, command) = load_comment_card(
        next,
        id,
        path,
        owner,
        emit,
        refresh~,
      )
      next = loaded
      commands.push(command)
    }
  }
  (next, @rabbita.batch(commands))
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
  let (next, cards) = load_expanded_comments(next, path, owner, emit)
  (next, @rabbita.batch([active, resolved, cards]))
}

///|
fn Comments::switch_to(self : Comments, mode : CommentMode) -> Comments {
  {
    ..self,
    mode,
    replying: false,
    post_error: "",
    reveal: FollowDiscussion,
    hovered_quote: None,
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
fn Comments::composer(self : Comments) -> String {
  guard self.comments_open() else { return "" }
  match self.mode {
    WriteComment => "new"
    ReadThread(id) if self.replying &&
      self.card(id).detail is Some({ thread: { resolved: false, .. }, .. }) =>
      id
    _ => ""
  }
}

///|
fn Comments::composer_key(self : Comments) -> String {
  let slot = self.composer()
  if slot.is_empty() {
    ""
  } else {
    slot + ":" + self.composer_revision.to_string()
  }
}

///|
fn Comments::with_draft(self : Comments, draft : CommentDraft) -> Comments {
  match self.mode {
    WriteComment =>
      { ..self, new_draft: { ..self.new_draft, message: draft, }, }
    ReadThread(id) => self.with_reply_draft(id, draft)
    BrowseComments => self
  }
}

///|
fn Comments::with_reply_draft(
  self : Comments,
  id : String,
  draft : CommentDraft,
) -> Comments {
  let reply_drafts = self.reply_drafts.copy()
  if draft.text.is_empty() {
    reply_drafts.remove(id)
  } else {
    reply_drafts[id] = draft
  }
  { ..self, reply_drafts, }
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
            hovered_quote: None,
          },
          change_comments_dialog(dialog, true, opener~),
        )
      } else {
        ({ ..state, panel, hovered_quote: None, }, @rabbita.none)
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
          hovered_quote: None,
        },
        change_comments_dialog(dialog, false),
      )
    NewComment(range) if can_edit && !state.posting => {
      let draft = state.new_draft
      let target = if !draft.message.text.trim().is_empty() {
        draft.target
      } else if range {
        let target = capture_comment_target(editor, session)
        if target is None {
          return (state, @rabbita.none)
        }
        target
      } else {
        None
      }
      let next = {
        ..state.switch_to(WriteComment),
        open: true,
        panel: CommentsPanel,
        new_draft: { ..draft, target, },
      }
      let (next, load) = refresh_comment_panel(next, path, owner, emit)
      (
        next,
        @rabbita.batch([
          load,
          change_comments_dialog(dialog, true, compose=true),
        ]),
      )
    }
    OpenComment(id, CommentLink) if state.posting =>
      ({ ..state, pending_link: Some(id), }, @rabbita.none)
    OpenComment(id, origin) if !state.posting => {
      let next = if state.selected() == Some(id) {
        state
      } else {
        state.switch_to(ReadThread(id))
      }
      let resolved = match origin {
        CommentListRow(resolved) => resolved
        _ => next.thread_resolved(id)
      }
      let cached = next.card(id)
      let next = if cached.detail is Some(detail) &&
        detail.thread.resolved != resolved {
        next.set_card(id, {
          ..cached,
          detail: Some({ ..detail, thread: { ..detail.thread, resolved, }, }),
        })
      } else {
        next
      }
      let open_reply = can_edit && !resolved
      let (next, load) = load_comment_card(
        {
          ..next.allow_expansion(id),
          open: true,
          panel: CommentsPanel,
          resolved: if origin is CommentLink && resolved {
            { ..next.resolved, expanded: true, }
          } else {
            next.resolved
          },
          replying: next.replying || open_reply,
          jump: state.jump + 1,
          hovered_quote: None,
          reveal: match origin {
            CommentMarkerClick => StayAtMarker
            CommentListRow(_) => ViewCommentSource
            CommentLink => FollowDiscussion
          },
        },
        id,
        path,
        owner,
        emit,
        cursor=if origin is CommentLink { "" } else { next.card(id).cursor },
        refresh=!state.card(id).loading ||
          (origin is CommentListRow(_) && next.card(id).detail != cached.detail) ||
          (origin is CommentLink && state.card(id).cursor != ""),
      )
      let (next, list) = if next.page is None && !next.loading {
        load_comments(next, path, owner, emit)
      } else {
        (next, @rabbita.none)
      }
      let (next, resolved_list) = if origin is CommentLink &&
        resolved &&
        !next.resolved.loading {
        load_resolved_comments(next, path, owner, emit)
      } else {
        (next, @rabbita.none)
      }
      let opens_panel = match origin {
        CommentListRow(_) => @rabbita.none
        CommentLink => change_comments_dialog(dialog, true)
        CommentMarkerClick =>
          change_comments_dialog(dialog, true, from_marker=true)
      }
      let focus_reply = open_reply &&
        next.card(id).detail is Some({ thread: { resolved: false, .. }, .. })
      let focus = focus_reply ||
        origin is CommentLink ||
        origin is CommentListRow(_) ||
        (origin is CommentMarkerClick && comments_compact())
      (
        next,
        @rabbita.batch([
          load,
          list,
          resolved_list,
          opens_panel,
          reveal_comment_card(
            dialog,
            id,
            focus~,
            slot=if focus_reply { "input" } else { "thread" },
          ),
        ]),
      )
    }
    VisibleCommentsChanged(ids, animate) if ids != state.visible_threads => {
      let entered = ids.iter().any(id => !state.visible_threads.contains(id))
      let collapsed_threads = state.collapsed_threads.filter(id => {
        ids.contains(id)
      })
      let animated_threads = state.animated_threads.copy()
      for id in ids.iter().concat(state.visible_threads.iter()) {
        if ids.contains(id) != state.visible_threads.contains(id) {
          if animate {
            animated_threads.insert(id)
          } else {
            animated_threads.remove(id)
          }
        }
      }
      let (next, load) = load_expanded_comments(
        { ..state, visible_threads: ids, collapsed_threads, animated_threads, },
        path,
        owner,
        emit,
      )
      let follow = if entered && !(state.mode is WriteComment) {
        follow_visible_comments(dialog, animate)
      } else {
        @rabbita.none
      }
      (next, @rabbita.batch([load, follow]))
    }
    ReplyToComment(id) if can_edit &&
      !state.posting &&
      state.card(id).detail is Some({ thread: { resolved: false, .. }, .. }) => {
      let next = state.switch_to(ReadThread(id))
      (
        { ..next, replying: true, reveal: StayAtMarker, },
        reveal_comment_card(dialog, id, focus=true, slot="input"),
      )
    }
    ReplyComposerBlurred(key) if state.replying &&
      state.composer_key() == key &&
      !state.posting => ({ ..state.switch_to(BrowseComments), }, @rabbita.none)
    CloseCommentReply if !state.posting && state.selected() is Some(id) =>
      (
        { ..state, replying: false, post_error: "", },
        reveal_comment_card(dialog, id, focus=true, slot="reply"),
      )
    CommentCardCursor(id, cursor) if !state.posting && !state.card(id).loading =>
      load_comment_card(state, id, path, owner, emit, cursor~, refresh=true)
    CommentCardLoaded(id, ticket, response) if state.card(id).ticket == ticket => {
      let card = { ..state.card(id), loading: false, }
      let (card, command) = match response.status {
        200 =>
          (
            { ..card, detail: Some(@json.from_json(response.data)), } catch {
              _ => { ..card, error: "comments.loadFailed", }
            },
            @rabbita.none,
          )
        401 => ({ ..card, detail: None, }, expired)
        403 | 404 =>
          (
            { ..card, detail: None, error: "comments.unavailable", },
            @rabbita.none,
          )
        _ => ({ ..card, error: "comments.loadFailed", }, @rabbita.none)
      }
      let next = state.set_card(id, card)
      let confirmed = state.resolve_request(id) is Some(key) &&
        response.status == 200 &&
        card.detail is Some({ saved_reply_request: Some(saved), .. }) &&
        key == saved
      let next = if confirmed {
        let next = next.with_reply_draft(id, empty_comment_draft)
        if state.selected() == Some(id) {
          {
            ..next,
            composer_revision: next.composer_revision + 1,
            post_error: "",
            reveal: StayAtMarker,
          }
        } else {
          next
        }
      } else {
        next
      }
      let selected = state.selected() == Some(id) && state.comments_open()
      let first_detail = state.card(id).detail is None
      let linked = state.reveal is FollowDiscussion
      let moved = card.detail is Some(detail) &&
        state.thread_resolved(id) != detail.thread.resolved
      let reveal_resolved = selected &&
        card.detail is Some({ thread: { resolved: true, .. }, .. }) &&
        (moved || (linked && (!state.resolved.expanded || first_detail)))
      let (next, resolved_list) = if reveal_resolved && !next.resolved.expanded {
        load_resolved_comments(
          { ..next, resolved: { ..next.resolved, expanded: true, }, },
          path,
          owner,
          emit,
        )
      } else {
        (next, @rabbita.none)
      }
      let next = if state.selected() == Some(id) &&
        (
          card.detail is None ||
          card.detail is Some({ thread: { resolved: true, .. }, .. })
        ) {
        { ..next, replying: false, }
      } else if selected && moved {
        { ..next, replying: can_edit, }
      } else {
        next
      }
      let focus = if selected &&
        (
          moved ||
          reveal_resolved ||
          (confirmed && next.replying) ||
          (first_detail && (linked || next.replying))
        ) {
        reveal_comment_card(
          dialog,
          id,
          focus=true,
          slot=if next.replying { "input" } else { "thread" },
        )
      } else {
        @rabbita.none
      }
      (next, @rabbita.batch([command, resolved_list, focus]))
    }
    CommentLinkCleared => ({ ..state, pending_link: None, }, @rabbita.none)
    ResolvedCommentsToggled(expanded) if state.resolved.expanded != expanded => {
      let resolved = {
        ..state.resolved,
        expanded,
        ticket: state.resolved.ticket + 1,
        loading: false,
      }
      let next = if !expanded &&
        state.selected() is Some(id) &&
        state.thread_resolved(id) &&
        !state.posting {
        state.switch_to(BrowseComments)
      } else {
        state
      }
      load_resolved_comments({ ..next, resolved, }, path, owner, emit)
    }
    ResolvedCommentsCursor(cursor) if !state.resolved.loading && !state.posting => {
      let resolved = { ..state.resolved, cursor, page: None, load_error: "", }
      let next = if state.selected() is Some(id) && state.thread_resolved(id) {
        state.switch_to(BrowseComments)
      } else {
        state
      }
      load_resolved_comments({ ..next, resolved, }, path, owner, emit)
    }
    CloseCommentCard(id) if !state.posting => {
      let next = if state.selected() == Some(id) {
        state.switch_to(BrowseComments)
      } else {
        state
      }
      let collapsed_threads = next.collapsed_threads.copy()
      if next.visible_threads.contains(id) {
        collapsed_threads.insert(id)
      }
      (
        { ..next, collapsed_threads, hovered_quote: state.hovered_quote, },
        reveal_comment_card(dialog, id, focus=true),
      )
    }
    CloseNewComment if !state.posting => {
      let (next, load) = refresh_comment_panel(
        state.switch_to(BrowseComments),
        path,
        owner,
        emit,
      )
      (next, @rabbita.batch([load, focus_comment_heading(dialog, "new")]))
    }
    CommentCursor(cursor) if !state.loading && !state.posting =>
      load_comments(
        { ..state.switch_to(BrowseComments), cursor, page: None, },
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
                  ..empty_comment_summary,
                  anchors: @json.from_json(response.data),
                }
              _ => @json.from_json(response.data)
            }
          } catch {
            _ => state.summary
          }
          let resolved = if summary.resolved_count == Some(0) &&
            state.summary.resolved_count != Some(0) {
            {
              expanded: false,
              cursor: "",
              page: None,
              ticket: next.resolved.ticket + 1,
              loading: false,
              load_error: "",
            }
          } else {
            next.resolved
          }
          let (next, cards) = load_expanded_comments(
            { ..next, summary, resolved, },
            path,
            owner,
            emit,
            refresh=true,
          )
          if summary.resolved_count is None &&
            !resolved.loading &&
            resolved.page is None {
            let (next, fallback) = load_resolved_comments(
              next, path, owner, emit,
            )
            (next, @rabbita.batch([cards, fallback]))
          } else {
            (next, cards)
          }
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
        return ({ ..next, page: None, cards: {}, }, expired)
      }
      if response.status == 200 {
        let loaded = {
          ..next,
          page: Some(@json.from_json(response.data)),
          load_error: "",
        } catch {
          _ => { ..next, load_error: "comments.loadFailed", }
        }
        return (loaded, @rabbita.none)
      }
      (
        if response.status == 404 || response.status == 403 {
          { ..next, page: None, cards: {}, load_error: "comments.unavailable", }
        } else {
          { ..next, load_error: "comments.loadFailed", }
        },
        @rabbita.none,
      )
    }
    CommentInput(key, document) if !state.posting && state.composer_key() == key => {
      let draft = state.active_draft()
      let text = document.plain_text()
      let next = state.with_draft({
        document,
        text,
        request_id: if draft.text == text {
          draft.request_id
        } else {
          ""
        },
        resolve_requested: draft.resolve_requested && draft.text == text,
      })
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
    SubmitComment(resolve) if can_edit && !state.posting => {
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
        WriteComment if !resolve => {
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
        ReadThread(id) if state.replying &&
          state.card(id).detail is Some({ thread: { resolved: false, .. }, .. }) => {
          if resolve {
            payload["resolve"] = Json(true)
          }
          path + "/" + encoded(id) + "/replies"
        }
        _ => return (state, @rabbita.none)
      }
      (
        {
          ..state.with_draft({
            ..draft,
            request_id,
            resolve_requested: resolve || draft.resolve_requested,
          }),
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
    SetCommentResolved(id, resolved) if can_edit &&
      !state.posting &&
      !state.card(id).loading => {
      let next = if state.selected() == Some(id) {
        state
      } else {
        state.switch_to(ReadThread(id))
      }
      (
        { ..next, posting: true, post_error: "", },
        request(
          path + "/" + encoded(id),
          "PUT",
          { "resolved": Json(resolved) },
          emit.map(response => CommentWritten(response, Some(resolved))),
          owner~,
        ),
      )
    }
    CommentWritten(response, resolved) if state.posting => {
      let resolved = match (response.status, response.data) {
        (201, { "id": String(_), "resolved": True, .. }) => Some(true)
        (201, { "id": String(_), "resolved": False, .. }) => Some(false)
        (204, _) => resolved
        _ => None
      }
      let next = { ..state, posting: false, pending_link: None, }
      let (next, summary) = if (
          response.status == 201 && state.mode is WriteComment
        ) ||
        resolved is Some(_) {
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
    PreviewCommentQuote(anchor) if state.comments_open() =>
      ({ ..state, hovered_quote: Some(anchor), }, @rabbita.none)
    ClearCommentQuote(id) if state.hovered_quote is Some(anchor) &&
      anchor.id == id => ({ ..state, hovered_quote: None, }, @rabbita.none)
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
  let state = if response.status == 201 &&
    response.data is { "id": String(id), .. } {
    let next = {
      ..state.with_draft(empty_comment_draft),
      composer_revision: state.composer_revision + 1,
    }
    if state.mode is WriteComment {
      let next = {
        ..next.switch_to(ReadThread(id)),
        replying: true,
        new_draft: { message: empty_comment_draft, target: None, },
        jump: state.jump + 1,
      }
      let (next, load) = refresh_comment_panel(next, path, owner, emit)
      return (
        next,
        @rabbita.batch([load, reveal_comment_card(dialog, id, focus=true)]),
      )
    }
    if resolved is None && state.selected() is Some(thread) {
      let (next, load) = load_comment_card(
        next,
        thread,
        path,
        owner,
        emit,
        cursor="",
        refresh=true,
      )
      return (
        next,
        @rabbita.batch([
          load,
          reveal_comment_card(dialog, thread, focus=true, slot="input"),
        ]),
      )
    }
    next
  } else {
    state
  }
  if resolved is Some(resolved) && state.selected() is Some(id) {
    let card = state.card(id)
    let detail = card.detail.map(detail => {
      ..detail,
      thread: { ..detail.thread, resolved, },
    })
    let open_page = state.page.map(page => {
      ..page,
      threads: page.threads.filter(thread => thread.id != id || !resolved),
    })
    let resolved_page = state.resolved.page.map(page => {
      ..page,
      threads: page.threads.filter(thread => thread.id != id || resolved),
    })
    let next = {
      ..state.set_card(id, {
        ..card,
        detail,
        ticket: card.ticket + 1,
        loading: false,
      }),
      page: open_page,
      ticket: state.ticket + 1,
      loading: false,
      resolved: {
        ..state.resolved,
        page: resolved_page,
        expanded: resolved || state.resolved.expanded,
        ticket: state.resolved.ticket + 1,
        loading: false,
      },
      replying: !resolved,
      reveal: StayAtMarker,
      summary: if resolved {
        {
          ..state.summary,
          anchors: state.summary.anchors.filter(anchor => anchor.id != id),
        }
      } else {
        state.summary
      },
    }
    let (next, replies) = if response.status == 201 {
      load_comment_card(next, id, path, owner, emit, cursor="", refresh=true)
    } else {
      (next, @rabbita.none)
    }
    let (next, load) = refresh_comment_panel(next, path, owner, emit)
    return (
      next,
      @rabbita.batch([
        replies,
        load,
        reveal_comment_card(
          dialog,
          id,
          focus=true,
          slot=if resolved { "thread" } else { "input" },
        ),
      ]),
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
  if (
      response.status == 409 || response.status == 404 || response.status == 403
    ) &&
    next.selected() is Some(id) {
    load_comment_card(next, id, path, owner, emit, refresh=true)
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
      let remember = if !comments_compact() && preferred != input.2 {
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
        cards: {},
        visible_threads: [],
        collapsed_threads: Set([]),
        animated_threads: Set([]),
        replying: false,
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
        composer_revision: 0,
        pending_link: None,
        jump: 0,
        reveal: FollowDiscussion,
        hovered_quote: None,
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
      let next = if state.comments_open() != next.comments_open() {
        { ..next, animated_threads: Set([]), }
      } else if next.comments_open() && state.selected() != next.selected() {
        let animated_threads = next.animated_threads.copy()
        if state.selected() is Some(id) {
          animated_threads.insert(id)
        }
        if next.selected() is Some(id) {
          animated_threads.insert(id)
        }
        { ..next, animated_threads, }
      } else {
        next
      }
      let remember = if state.open && !next.open && !comments_compact() {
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
  let unresolved_count = state.map(state => state.summary.unresolved_count)
  let triggers = active_panel.view3(language, unresolved_count, (
    active,
    language,
    unresolved,
  ) => {
    div(class="document-panel-triggers", [
      document_panel_trigger(id, active, OutlinePanel, language, emit),
      document_panel_trigger(
        id,
        active,
        CommentsPanel,
        language,
        emit,
        unresolved~,
      ),
      if can_share {
        document_panel_trigger(id, active, SharingPanel, language, emit)
      } else {
        nothing
      },
    ])
  })
  let compact_actions = active_panel.map3(language, unresolved_count, (
    active,
    language,
    unresolved,
  ) => {
    let panels = [OutlinePanel, CommentsPanel]
    if can_share {
      panels.push(SharingPanel)
    }
    panels.map(panel => {
      document_panel_trigger(
        id,
        active,
        panel,
        language,
        emit,
        compact=true,
        unresolved~,
      )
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
  let author_profile = mention_profile_card(
    id,
    data.document.id,
    owner,
    language,
    comment_authors=true,
  )
  let composer = if can_edit {
    comment_field_component(
      state,
      id,
      data.document.id,
      owner,
      language,
      expired,
      emit,
    )
  } else {
    @rabbita.Val::constant(nothing)
  }
  let panel_extras = share
    .map3(modal_toasts, author_profile, (share, toasts, profile) => {
      (share, @html.fragment([toasts, profile]))
    })
    .map2(composer, (extras, composer) => (extras.0, extras.1, composer))
  let revision = live.map(live => live.revision)
  let document_projection = editor.state.map(view => {
    (view.snapshot.document, view.composing)
  })
  let composing = document_projection.map(projection => projection.1)
  let card_ranges = state
    .map(state => {
      let targets = Map([])
      for id, card in state.cards {
        if card.detail
          is Some(
            { thread: { target: Some(target), document_revision, .. }, .. },
          ) {
          targets[id] = (target, document_revision)
        }
      }
      targets
    })
    .map3(revision, document_projection, (targets, revision, projection) => {
      let ranges : Set[String] = Set([])
      if !targets.is_empty() && !projection.1 {
        let resolve = session.text_range_resolver()
        for id, (target, minimum_revision) in targets {
          if revision >= minimum_revision && target.resolve(resolve) is Some(_) {
            ranges.insert(id)
          }
        }
      }
      ranges
    })
  let markers = state
    .map(state => state.summary.anchors)
    .map3(revision, document_projection, (anchors, revision, _) => {
      if anchors.is_empty() {
        return []
      }
      let resolve = session.text_range_resolver()
      anchors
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
    })
  let marker_json = markers.map2(composing, (markers, composing) => {
    if composing {
      "[]"
    } else {
      @json.to_json(markers).stringify()
    }
  })
  let anchor_order = markers.map(markers => {
    let positions = Map([])
    for marker in markers {
      positions[marker.id] = marker.start
    }
    positions
  })
  let range_target = state.map(state => {
    guard state.comments_open() else { return None }
    match state.mode {
      WriteComment => state.new_draft.target.map(draft => (draft.target, 0))
      ReadThread(id) if state.card(id).detail is Some({ thread, .. }) =>
        thread.target.map(target => (target, thread.document_revision))
      _ => None
    }
  })
  // Only recalculate sticky positions when their target or the document changes.
  let resolve_annotation = (
    target : (CommentTarget, Int32)?,
    revision : Int32,
    projection : (@core.Document, Bool),
  ) => {
    guard target is Some((target, minimum_revision)) &&
      revision >= minimum_revision &&
      !projection.1 else {
      return None
    }
    target
    .resolve((a, b) => session.resolve_text_range(a, b))
    .map(range => (range.block, range.start, range.end, range.text))
  }
  let range = range_target.map3(
    revision, document_projection, resolve_annotation,
  )
  let hover_range = state
    .map(state => {
      state.hovered_quote.map(anchor => {
        (anchor.target, anchor.document_revision)
      })
    })
    .map3(revision, document_projection, resolve_annotation)
  let reveal = state.map(state => {
    let hidden = state.selected() is Some(id) &&
      state.card(id).detail is Some({ thread: { resolved: true, .. }, .. }) &&
      state.reveal != ViewCommentSource
    let jump = if state.mode is ReadThread(_) &&
      state.reveal != StayAtMarker &&
      (state.reveal is ViewCommentSource || !comments_compact()) {
      state.jump
    } else {
      0
    }
    (hidden, jump)
  })
  let annotation = range.map3(hover_range, reveal, (range, hovered, reveal) => {
    let (hidden, jump) = reveal
    match hovered {
      Some(preview) => (Some(preview), 0)
      None => (if hidden { None } else { range }, jump)
    }
  })
  let annotations = marker_json.map2(annotation, (markers, annotation) => {
    paint_comment_markers(editor.id, markers)
    let (range, jump) = annotation
    if range is Some((block, start, end, text)) {
      paint_comment_range(editor.id, block, start, end, text, jump)
    } else {
      paint_comment_range(editor.id, "", 0, 0, "", 0)
    }
  })
  let panel = state.view8(
    language,
    live,
    composing,
    range.map3(card_ranges, anchor_order, (range, cards, order) => {
      (range, cards, order)
    }),
    annotations,
    outline,
    panel_extras,
    (state, language, live, composing, range, _, outline, panel_extras) => {
      let (range, card_ranges, anchor_order) = range
      let (share, toasts, composer) = panel_extras
      document_panel_view(
        state,
        id,
        language,
        outline,
        share,
        toasts,
        composer,
        can_edit,
        can_share,
        live,
        comment_target_status(state.new_draft.target, live, composing, _ => {
          range is Some(_)
        }),
        card_ranges,
        anchor_order,
        emit,
      )
    },
  )
  (triggers, compact_actions, panel, emit.map(_ => NewComment(true)))
}
