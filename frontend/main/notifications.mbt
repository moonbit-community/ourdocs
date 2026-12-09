///|
#derive(Eq, FromJson)
priv struct InboxItem {
  id : String
  document_id : String
  title : String
  mention_id : String
  actor : String
  created_at : String
  unread : Bool
  todo_preview : String?
  thread_id : String?
  comment_kind : String?
}

///|
#derive(Eq, FromJson)
priv struct InboxPage {
  items : Array[InboxItem]
  unread : Int32
  next : String?
}

///|
#derive(Eq)
priv struct Inbox {
  open : Bool
  unread_only : Bool
  before : String
  page : InboxPage
  ticket : Int32
  loading : Bool
  loaded : Bool
  failed : Bool
  marking : Bool
  read_failed : Bool
}

///|
priv enum InboxMsg {
  InboxOpened(Bool)
  RefreshInbox
  InboxScope(Bool)
  InboxPageAt(String)
  InboxLoaded(Int32, Response)
  InboxVisit(InboxItem)
  MarkInboxRead
  InboxRead(Response)
}

///|
suberror InboxBinding {
  InboxBinding(@rabbita.Emit[InboxMsg])
}

///|
extern "js" fn watch_inbox(
  toggle : (Bool) -> Unit,
  refresh : () -> Unit,
) -> () -> Unit =
  #|(toggle, refresh) => {
  #| const abort=new AbortController(), options={signal:abort.signal,capture:true};
  #| const panel=()=>document.getElementById('notification-inbox');
  #| const bell=()=>document.getElementById('notification-bell');
  #| const native='showPopover' in HTMLElement.prototype;
  #| document.addEventListener('toggle',event=>{
  #|   if(event.target===panel())toggle(event.newState==='open');
  #| },options);
  #| document.addEventListener('close',event=>{
  #|   if(event.target.id==='notification-inbox')toggle(false);
  #| },options);
  #| matchMedia('(max-width: 820px)').addEventListener('change',()=>{
  #|   const current=panel();
  #|   if(current?.open)current.close();else if(current?.matches(':popover-open'))current.hidePopover();
  #|   toggle(false);
  #| },options);
  #| if(!native) {
  #|   const set=(open,focus=false)=>{if(!panel())return;panel().toggleAttribute('data-open',open);bell()?.setAttribute('aria-expanded',String(open));if(focus)bell()?.focus();toggle(open);};
  #|   document.addEventListener('click',event=>{if(panel()?.hasAttribute('popover')&&event.target.closest?.('#notification-bell'))set(!panel()?.hasAttribute('data-open'));},options);
  #|   document.addEventListener('pointerdown',event=>{if(panel()?.hasAttribute('data-open')&&!panel().contains(event.target)&&!bell()?.contains(event.target))set(false);},options);
  #|   document.addEventListener('keydown',event=>{if(event.key==='Escape'&&panel()?.hasAttribute('data-open')){event.preventDefault();event.stopPropagation();set(false,true);}},options);
  #| }
  #| let poll;
  #| const schedule=()=>{
  #|   clearTimeout(poll);
  #|   if(!document.hidden)poll=setTimeout(()=>{if(!document.hidden){refresh();schedule();}},45000+Math.random()*30000);
  #| };
  #| const ready=()=>{if(!document.hidden)refresh();schedule();};
  #| schedule();
  #| document.addEventListener('visibilitychange',ready,options);
  #| window.addEventListener('focus',ready,options);
  #| window.addEventListener('online',ready,options);
  #| return()=>{clearTimeout(poll);abort.abort();};
  #| }

///|
extern "js" fn hide_inbox() -> Unit =
  #|()=>{const panel=document.getElementById('notification-inbox');if(!panel)return;if(panel.open)panel.close();else if(panel.hidePopover){if(panel.matches(':popover-open'))panel.hidePopover();}else if(panel.hasAttribute('data-open'))document.getElementById('notification-bell')?.click();}

///|
extern "js" fn inbox_visible() -> Bool =
  #|()=>!document.hidden

///|
extern "js" fn notification_date(value : String, language : String) -> String =
  #|(value,language)=>{
  #| const date=new Date(value);if(Number.isNaN(date.getTime()))return value;
  #| const zone=window[Symbol.for('ourdocs.timezone')];
  #| return new Intl.DateTimeFormat(language,{month:'short',day:'numeric',hour:'numeric',minute:'2-digit',...(zone&&zone!=='system'?{timeZone:zone}:{})}).format(date);
  #| }

///|
fn load_inbox_binding(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is InboxBinding(emit) else { return None }
  let mut emit = emit
  let stop = watch_inbox(open => scheduler.add(emit(InboxOpened(open))), () => {
    scheduler.add(emit(RefreshInbox))
  })
  Some({
    unload: _ => stop(),
    update_tagger: value => if value is InboxBinding(updated) { emit = updated },
  })
}

///|
fn load_inbox(
  state : Inbox,
  emit : @rabbita.Emit[InboxMsg],
  owner : String,
) -> (Inbox, @rabbita.Cmd) {
  let ticket = state.ticket + 1
  let path = if !state.open {
    "/api/notifications?comments=1&summary=1"
  } else {
    "/api/notifications?comments=1&unread=" +
    (if state.unread_only { "1" } else { "0" }) +
    "&before=" +
    (if state.before.is_empty() { "0" } else { encoded(state.before) })
  }
  (
    { ..state, ticket, loading: true, },
    request(
      path,
      "GET",
      Json::null(),
      emit.map(response => InboxLoaded(ticket, response)),
      owner~,
    ),
  )
}

///|
fn notifications_component(
  user : User,
  language : @rabbita.Val[String],
  compact : @rabbita.Val[Bool],
  expired : @rabbita.Cmd,
  visit_notification : @rabbita.Emit[(String, String, @rabbita.Cmd)],
) -> @rabbita.Val[@html.Html] {
  let owner = user.id
  let (state, emit) = @rabbita.create_state_with_init(
    init=emit => {
      load_inbox(
        {
          open: false,
          unread_only: false,
          before: "",
          page: { items: [], unread: 0, next: None, },
          ticket: 0,
          loading: false,
          loaded: false,
          failed: false,
          marking: false,
          read_failed: false,
        },
        emit,
        owner,
      )
    },
    update=(state : Inbox, msg, emit) => {
      match msg {
        RefreshInbox if !state.loading && inbox_visible() =>
          load_inbox(state, emit, owner)
        InboxOpened(open) if open != state.open =>
          if open {
            load_inbox(
              { ..state, open, before: "", loaded: false, failed: false, },
              emit,
              owner,
            )
          } else {
            (
              { ..state, open, loading: false, ticket: state.ticket + 1, },
              @rabbita.none,
            )
          }
        InboxScope(unread_only) if unread_only != state.unread_only =>
          load_inbox(
            { ..state, unread_only, before: "", loaded: false, failed: false, },
            emit,
            owner,
          )
        InboxPageAt(before) if before != state.before =>
          load_inbox(
            { ..state, before, loaded: false, failed: false, },
            emit,
            owner,
          )
        InboxLoaded(ticket, response) if ticket == state.ticket => {
          if response.status == 401 {
            return ({ ..state, loading: false, }, expired)
          }
          let page : InboxPage? = if response.status == 200 {
            Some(@json.from_json(response.data)) catch {
              _ => None
            }
          } else {
            None
          }
          if page is Some(page) {
            (
              {
                ..state,
                page,
                loading: false,
                loaded: state.open,
                failed: false,
              },
              @rabbita.none,
            )
          } else {
            (
              {
                ..state,
                page: { ..state.page, items: [], next: None, },
                loading: false,
                loaded: false,
                failed: true,
              },
              @rabbita.none,
            )
          }
        }
        InboxVisit(item) => {
          let close = @cmd.custom_cmd(_ => hide_inbox(), kind=@cmd.after_render)
          if !item.unread {
            return (state, close)
          }
          (
            { ..state, read_failed: false, },
            @rabbita.batch([
              close,
              request(
                "/api/notifications/read?comments=1",
                "POST",
                { "id": Json(item.id) },
                emit.map(response => InboxRead(response)),
                owner~,
              ),
            ]),
          )
        }
        MarkInboxRead if !state.marking && state.page.unread > 0 =>
          (
            { ..state, marking: true, read_failed: false, },
            request(
              "/api/notifications/read?comments=1",
              "POST",
              { "all": Json(true) },
              emit.map(response => InboxRead(response)),
              owner~,
            ),
          )
        InboxRead(response) => {
          let next = { ..state, marking: false, }
          if response.status == 401 {
            (next, expired)
          } else if response.status == 204 {
            load_inbox(next, emit, owner)
          } else {
            ({ ..next, read_failed: true, }, @rabbita.none)
          }
        }
        _ => (state, @rabbita.none)
      }
    },
    subscriptions=(_, emit) => {
      @sub.custom_sub(
        "notifications:" + owner,
        Local,
        InboxBinding(emit),
        @sub.SubLoader(load_inbox_binding),
      )
    },
  )
  state.view3(language, compact, (state, language, compact) => {
    inbox_view(state, language, compact, emit, visit_notification)
  })
}

///|
fn inbox_view(
  state : Inbox,
  language : String,
  compact : Bool,
  emit : @rabbita.Emit[InboxMsg],
  visit_notification : @rabbita.Emit[(String, String, @rabbita.Cmd)],
) -> @html.Html {
  let label = @i18n.text(language, "inbox.title")
  let unread = state.page.unread
  let inbox_id = "notification-inbox"
  let bell_id = "notification-bell"
  let panel_attrs = Attrs::build().aria_labelledby("notification-heading")
  let bell_attrs = Attrs::build()
    .aria_controls(inbox_id)
    .aria_label(
      if unread == 0 {
        label
      } else {
        @i18n.text(language, "inbox.unreadLabel", count=unread)
      },
    )
    .data_set("tooltip", label)
  let content = [
    header(class="notification-header ui-bottom-sheet-header", [
      h2(id="notification-heading", label),
      button(
        type_="button",
        class="notification-mark-all",
        disabled=unread == 0 || state.marking,
        on_click=emit(MarkInboxRead),
        @i18n.text(language, "inbox.markAll"),
      ),
      if compact {
        button(
          type_="button",
          class="icon-button ui-bottom-sheet-dismiss",
          attrs=Attrs::build()
            .autofocus(true)
            .aria_label(@i18n.text(language, "inbox.close")),
          on_click=@modal.close(inbox_id),
          icon("close"),
        )
      } else {
        nothing
      },
    ]),
    div(
      class="notification-filters",
      attrs=Attrs::build()
        .role("group")
        .aria_label(@i18n.text(language, "inbox.filter")),
      [false, true].map(unread_only => {
        button(
          type_="button",
          class="notification-filter",
          attrs=Attrs::build().aria_pressed(
            (state.unread_only == unread_only).to_string(),
          ),
          on_click=emit(InboxScope(unread_only)),
          @i18n.text(
            language,
            if unread_only {
              "inbox.unread"
            } else {
              "inbox.all"
            },
          ),
        )
      }),
    ),
    if state.read_failed {
      p(
        class="notification-error",
        attrs=Attrs::build().role("status"),
        @i18n.text(language, "inbox.readFailed"),
      )
    } else {
      nothing
    },
    if state.failed {
      div(class="notification-empty", [
        p(
          attrs=Attrs::build().role("status"),
          @i18n.text(language, "inbox.failed"),
        ),
        button(
          type_="button",
          class="notification-mark-all",
          on_click=emit(RefreshInbox),
          @i18n.text(language, "action.retry"),
        ),
      ])
    } else if !state.loaded {
      div(class="notification-empty", p(@i18n.text(language, "inbox.loading")))
    } else if state.page.items.is_empty() {
      div(class="notification-empty", [
        p(
          class="notification-empty-title",
          @i18n.text(
            language,
            if state.unread_only {
              "inbox.caughtUp"
            } else {
              "inbox.empty"
            },
          ),
        ),
        p(
          @i18n.text(
            language,
            if state.unread_only {
              "inbox.noUnread"
            } else {
              "inbox.emptyHint"
            },
          ),
        ),
      ])
    } else {
      @html.ul(
        class="notification-list",
        state.page.items.map(item => {
          let actor = if item.actor.is_empty() {
            @i18n.text(language, "inbox.formerMember")
          } else {
            item.actor
          }
          let path = "/documents/\{encoded(item.document_id)}"
          let fragment = match item.thread_id {
            Some(id) => "comment-" + id
            None => "mention-" + item.mention_id
          }
          let href = path + "#" + fragment
          let message = match item.comment_kind {
            Some("comment") => "inbox.commentPosted"
            Some("reply") => "inbox.commentReply"
            Some("mention") => "inbox.commentMention"
            _ => "inbox.mentioned"
          }
          @html.li(
            a(
              class="notification-row",
              href~,
              escape=true,
              attrs=Attrs::build()
                .data_set("unread", item.unread.to_string())
                .on_click(event => {
                  if event.get_meta_key() ||
                    event.get_ctrl_key() ||
                    event.get_shift_key() ||
                    event.get_alt_key() {
                    @rabbita.none
                  } else {
                    event.prevent_default()
                    visit_notification((path, fragment, emit(InboxVisit(item))))
                  }
                }),
              [
                presence_avatar({
                  id: "",
                  name: actor,
                  color: None,
                  windows: 1,
                }),
                div(class="notification-row-content", [
                  span(
                    class="notification-message",
                    @i18n.text(language, message, params={ "name": actor }),
                  ),
                  span(class="notification-document", item.title),
                  match item.todo_preview {
                    Some(preview) =>
                      span(
                        class="notification-todo",
                        @i18n.text(language, "inbox.todoPreview", params={
                          "text": preview,
                        }),
                      )
                    None => nothing
                  },
                  @html.time(
                    class="notification-date",
                    attrs=Attrs::build().attribute("datetime", item.created_at),
                    notification_date(
                      item.created_at,
                      @i18n.locale(language).tag,
                    ),
                  ),
                ]),
                if item.unread {
                  span(
                    class="notification-unread-dot",
                    span(class="sr-only", @i18n.text(language, "inbox.unread")),
                  )
                } else {
                  nothing
                },
              ],
            ),
          )
        }),
      )
    },
    if state.loaded && (!state.before.is_empty() || state.page.next is Some(_)) {
      footer(class="notification-pagination", [
        if !state.before.is_empty() {
          button(
            type_="button",
            class="notification-mark-all",
            on_click=emit(InboxPageAt("")),
            @i18n.text(language, "inbox.latest"),
          )
        } else {
          nothing
        },
        if state.page.next is Some(next) {
          button(
            type_="button",
            class="notification-mark-all",
            on_click=emit(InboxPageAt(next)),
            @i18n.text(language, "inbox.older"),
          )
        } else {
          nothing
        },
      ])
    } else {
      nothing
    },
  ]
  div(class="notification-control", [
    button(
      id=bell_id,
      class="icon-button notification-bell",
      type_="button",
      attrs=if compact {
        bell_attrs.aria_haspopup("dialog").aria_expanded(state.open.to_string())
      } else {
        bell_attrs.attribute("popovertarget", inbox_id)
      },
      on_click=if compact {
        @modal.show(inbox_id, opener=bell_id)
      } else {
        @rabbita.none
      },
      [
        icon("bell"),
        if unread > 0 {
          span(
            class="notification-count",
            attrs=Attrs::build().aria_hidden("true"),
            if unread > 99 {
              "99+"
            } else {
              unread.to_string()
            },
          )
        } else {
          nothing
        },
      ],
    ),
    if compact {
      @modal.bottom_sheet(
        inbox_id,
        class="notification-inbox",
        attrs=panel_attrs,
        fallback_focus=bell_id,
        content,
      )
    } else {
      section(
        id=inbox_id,
        class="notification-inbox",
        attrs=panel_attrs.popover("auto"),
        content,
      )
    },
  ])
}
