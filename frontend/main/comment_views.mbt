///|
fn comment_message_view(
  message : CommentMessage,
  language : String,
  focus_timestamp~ : Bool = true,
) -> @html.Html {
  let author = if message.author.is_empty() {
    @i18n.text(language, "inbox.formerMember")
  } else {
    message.author
  }
  let locale = @i18n.locale(language).tag
  let time_attrs = Attrs::build()
    .attribute("datetime", message.created_at)
    .data_set("tooltip", comment_absolute_time(message.created_at, locale))
  let time_attrs = if focus_timestamp {
    time_attrs.tabindex(0)
  } else {
    time_attrs
  }
  span(class="comment-message", [
    span(class="comment-byline", [
      @html.strong(author),
      @html.time(
        attrs=time_attrs,
        comment_relative_time(
          message.created_at,
          locale,
          @i18n.text(language, "comments.justNow"),
        ),
      ),
    ]),
    span(class="comment-message-text", message.text),
  ])
}

///|
fn comment_pagination(
  cursor : String,
  next : String?,
  language : String,
  disabled : Bool,
  navigate : @rabbita.Emit[String],
) -> @html.Html {
  if cursor.is_empty() && next is None {
    return nothing
  }
  div(class="comment-pages", [
    if cursor.is_empty() {
      nothing
    } else {
      button(
        type_="button",
        class="text-button",
        disabled~,
        on_click=navigate(""),
        @i18n.text(language, "comments.newest"),
      )
    },
    if next is Some(next) {
      button(
        type_="button",
        class="text-button",
        disabled~,
        on_click=navigate(next),
        @i18n.text(language, "comments.older"),
      )
    } else {
      nothing
    },
  ])
}

///|
fn comment_list_page(
  page : CommentPage?,
  cursor : String,
  empty : String,
  language : String,
  emit : @rabbita.Emit[CommentMsg],
) -> @html.Html {
  guard page is Some(page) else { return nothing }
  if page.threads.is_empty() {
    return p(
      class="comment-empty",
      @i18n.text(
        language,
        if cursor.is_empty() {
          empty
        } else {
          "comments.emptyPage"
        },
      ),
    )
  }
  let locale = @i18n.locale(language).tag
  let rows : Map[String, @html.Html] = Map([])
  for thread in page.threads {
    rows[thread.id] = @html.li(
      button(
        type_="button",
        class="comment-row",
        on_click=emit(OpenComment(thread.id, CommentListRow)),
        attrs=Attrs::build()
          .data_set("comment-thread", thread.id)
          .data_set(
            "tooltip",
            comment_absolute_time(thread.root.created_at, locale),
          ),
        [
          comment_message_view(thread.root, language, focus_timestamp=false),
          if !thread.quote.is_empty() {
            span(class="comment-list-quote", thread.quote)
          } else {
            nothing
          },
          if thread.reply_count > 0 {
            span(
              class="comment-reply-count",
              @i18n.text(
                language,
                "comments.replyCount",
                count=thread.reply_count,
              ),
            )
          } else {
            nothing
          },
        ],
      ),
    )
  }
  @html.ul(class="comment-list", rows)
}

///|
fn comment_list_view(
  state : Comments,
  id : String,
  language : String,
  can_edit : Bool,
  emit : @rabbita.Emit[CommentMsg],
) -> @html.Html {
  let resolved = state.resolved
  @html.fragment([
    if can_edit {
      div(class="comment-list-controls", [
        button(
          type_="button",
          class="text-button comment-new",
          on_click=emit(NewComment(false)),
          @i18n.text(
            language,
            if state.new_draft.message.text.trim().is_empty() {
              "comments.new"
            } else {
              "comments.continueDraft"
            },
          ),
        ),
      ])
    } else {
      nothing
    },
    comment_list_page(
      state.page,
      state.cursor,
      "comments.emptyOpen",
      language,
      emit,
    ),
    comment_pagination(
      state.cursor,
      state.page.bind(page => page.next),
      language,
      state.loading || state.posting,
      emit.map(cursor => CommentCursor(cursor)),
    ),
    @html.details(
      id=id + "-resolved",
      class="comment-resolved",
      open=resolved.expanded,
      [
        @html.summary(class="comment-resolved-trigger", [
          icon("chevron-down"),
          span(@i18n.text(language, "comments.resolvedSection")),
        ]),
        if !resolved.load_error.is_empty() {
          div(class="comment-panel-notice", [
            p(
              attrs=Attrs::build().role("status"),
              @i18n.text(language, resolved.load_error),
            ),
            if resolved.load_error == "comments.loadFailed" {
              button(
                type_="button",
                class="text-button",
                disabled=resolved.loading,
                on_click=emit(RefreshComments),
                @i18n.text(language, "save.retry"),
              )
            } else {
              nothing
            },
          ])
        } else if resolved.loading && resolved.page is None {
          p(
            class="comment-panel-status",
            attrs=Attrs::build().role("status"),
            @i18n.text(language, "comments.loading"),
          )
        } else {
          nothing
        },
        comment_list_page(
          resolved.page,
          resolved.cursor,
          "comments.emptyResolved",
          language,
          emit,
        ),
        comment_pagination(
          resolved.cursor,
          resolved.page.bind(page => page.next),
          language,
          resolved.loading || state.posting,
          emit.map(cursor => ResolvedCommentsCursor(cursor)),
        ),
      ],
    ),
  ])
}

///|
fn comment_composer(
  state : Comments,
  id : String,
  language : String,
  compose : Bool,
  status : String,
  emit : @rabbita.Emit[CommentMsg],
) -> @html.Html {
  let draft = state.active_draft()
  @html.form(class="comment-composer", on_submit=emit(SubmitComment), [
    label(
      for_=id + "-input",
      @i18n.text(
        language,
        if compose {
          "comments.write"
        } else {
          "comments.reply"
        },
      ),
    ),
    @html.textarea(
      id=id + "-input",
      value=draft.text,
      rows=if compose { 4 } else { 2 },
      maxlength=4000,
      read_only=state.posting,
      attrs=Attrs::build()
        .data_set("comment-focus", "input")
        .aria_describedby(id + "-mention-hint"),
      on_input=emit.map(value => CommentInput(value)),
      nothing,
    ),
    div(class="comment-compose-actions", [
      p(
        id=id + "-mention-hint",
        class="comment-mention-hint",
        @i18n.text(language, "comments.mentionHint"),
      ),
      button(
        type_="submit",
        class="primary-button",
        disabled=state.posting ||
          draft.text.trim().is_empty() ||
          (draft.request_id.is_empty() && !status.is_empty()),
        @i18n.text(
          language,
          if state.posting {
            "comments.posting"
          } else if compose {
            "comments.post"
          } else {
            "comments.reply"
          },
        ),
      ),
    ]),
    if !status.is_empty() {
      p(
        class="comment-panel-status",
        attrs=Attrs::build().role("status"),
        @i18n.text(language, status),
      )
    } else {
      nothing
    },
  ])
}

///|
fn comment_thread_view(
  state : Comments,
  id : String,
  language : String,
  can_edit : Bool,
  live : LiveView,
  has_range : Bool,
  emit : @rabbita.Emit[CommentMsg],
) -> @html.Html {
  @html.fragment([
    div(class="comment-detail-heading", [
      button(
        type_="button",
        class="text-button comment-back",
        disabled=state.posting,
        on_click=emit(CommentList),
        [icon("back"), span(@i18n.text(language, "comments.back"))],
      ),
      @html.h3(
        class="sr-only",
        attrs=Attrs::build().tabindex(-1).data_set("comment-focus", "thread"),
        @i18n.text(language, "comments.discussion"),
      ),
    ]),
    if state.detail is Some(detail) {
      let thread = detail.thread
      @html.fragment([
        div(class="comment-thread-tools", [
          span(class="comment-thread-status", [
            if thread.resolved {
              icon("check")
            } else {
              nothing
            },
            span(
              @i18n.text(
                language,
                if thread.resolved {
                  "comments.resolved"
                } else {
                  "comments.open"
                },
              ),
            ),
          ]),
          if can_edit {
            button(
              type_="button",
              class="text-button",
              disabled=state.posting,
              on_click=emit(SetCommentResolved(!thread.resolved)),
              @i18n.text(
                language,
                if thread.resolved {
                  "comments.reopen"
                } else {
                  "comments.resolve"
                },
              ),
            )
          } else {
            nothing
          },
        ]),
        if thread.target is Some(_) || thread.source_url is Some(_) {
          div(class="comment-source", [
            if !thread.quote.is_empty() {
              @html.blockquote(class="comment-quote", thread.quote)
            } else {
              nothing
            },
            if has_range {
              button(
                type_="button",
                class="text-button",
                on_click=emit(JumpToComment),
                @i18n.text(language, "comments.jump"),
              )
            } else if thread.target is Some(_) {
              p(
                class="comment-panel-status",
                @i18n.text(
                  language,
                  if live.revision < thread.document_revision {
                    "comments.syncingSource"
                  } else {
                    "comments.targetUnavailable"
                  },
                ),
              )
            } else {
              nothing
            },
            match thread.source_url {
              Some(url) if url.has_prefix("https://") && @core.safe_link(url) =>
                a(
                  class="text-button",
                  href=url,
                  attrs=Attrs::build()
                    .attribute("target", "_blank")
                    .attribute("rel", "noopener noreferrer"),
                  @i18n.text(language, "comments.openFeishuSource"),
                )
              _ => nothing
            },
          ])
        } else {
          nothing
        },
        @html.ul(
          class="comment-messages",
          [
            @html.li(comment_message_view(thread.root, language)),
            ..detail.replies.map(message => {
              @html.li(comment_message_view(message, language))
            }),
          ],
        ),
        comment_pagination(
          state.cursor,
          detail.next,
          language,
          state.loading || state.posting,
          emit.map(cursor => CommentCursor(cursor)),
        ),
        if can_edit && !thread.resolved {
          comment_composer(state, id, language, false, "", emit)
        } else {
          nothing
        },
      ])
    } else {
      nothing
    },
  ])
}

///|
fn document_panel_trigger(
  id : String,
  state : Comments,
  panel : DocumentPanel,
  language : String,
  emit : @rabbita.Emit[CommentMsg],
  compact~ : Bool = false,
) -> @html.Html {
  let label = @i18n.text(language, panel.title_key())
  let (class, glyph) = match panel {
    CommentsPanel => ("comments-trigger", "comment")
    OutlinePanel => ("document-outline-trigger", "outline")
    SharingPanel => ("document-share-trigger", "share")
  }
  let opener = if compact {
    "reader-actions-trigger"
  } else {
    panel.trigger_id(id)
  }
  let expanded = (state.open && state.panel == panel).to_string()
  if compact {
    return button(
      type_="button",
      class="document-action-item compact-document-action",
      attrs=Attrs::build().aria_controls(id).aria_expanded(expanded),
      on_click=emit(ToggleDocumentPanel(panel, opener)),
      [icon(glyph), span(label)],
    )
  }
  button(
    id=opener,
    type_="button",
    class="icon-button " + class,
    attrs=Attrs::build()
      .aria_label(label)
      .aria_controls(id)
      .aria_expanded(expanded)
      .data_set("tooltip", label),
    on_click=emit(ToggleDocumentPanel(panel, opener)),
    icon(glyph),
  )
}

///|
fn document_panel_view(
  state : Comments,
  id : String,
  language : String,
  outline : @html.Html,
  share : @html.Html,
  toasts : @html.Html,
  can_edit : Bool,
  can_share : Bool,
  live : LiveView,
  session : @collab.Session,
  has_range : Bool,
  emit : @rabbita.Emit[CommentMsg],
) -> @html.Html {
  let close = @i18n.text(
    language,
    match state.panel {
      CommentsPanel => "comments.close"
      OutlinePanel => "outline.close"
      SharingPanel => "share.close"
    },
  )
  let attrs = Attrs::build()
    .aria_labelledby(id + "-title")
    .data_set("document-outline", (state.panel is OutlinePanel).to_string())
    .on_keydown(event => {
      if event.key() == "Escape" &&
        !event.is_composing() &&
        !event.get_default_prevented() &&
        !comments_compact() {
        event.prevent_default()
        event.stop_propagation()
        emit(CloseComments)
      } else {
        @rabbita.none
      }
    })
  let unresolved = state.summary.unresolved_count
  let comments_tab = Attrs::build().aria_pressed(
    (state.panel is CommentsPanel).to_string(),
  )
  let comments_tab = if unresolved > 0 {
    comments_tab.attribute(
      "aria-description",
      @i18n.text(language, "comments.unresolvedCount", count=unresolved),
    )
  } else {
    comments_tab
  }
  @modal.bottom_sheet(
    id,
    class="comments-dialog",
    attrs=if state.open { attrs } else { attrs.attribute("inert", "") },
    on_close=emit(CommentsClosed),
    light_dismiss=false,
    fallback_focus=if compact_document_tools() {
      "reader-actions-trigger"
    } else {
      state.panel.trigger_id(id)
    },
    [
      @html.header(class="comments-header ui-bottom-sheet-header", [
        @html.h2(
          id=id + "-title",
          class="sr-only",
          attrs=Attrs::build()
            .tabindex(-1)
            .attribute("autofocus", "")
            .data_set("comment-focus", "title"),
          @i18n.text(language, state.panel.title_key()),
        ),
        div(
          class="document-panel-switcher",
          attrs=Attrs::build()
            .role("group")
            .aria_label(@i18n.text(language, "documents.tools")),
          [
            button(
              type_="button",
              class="document-panel-option",
              attrs=Attrs::build().aria_pressed(
                (state.panel is OutlinePanel).to_string(),
              ),
              on_click=emit(SelectDocumentPanel(OutlinePanel)),
              @i18n.text(language, "outline.tab"),
            ),
            button(
              type_="button",
              class="document-panel-option",
              attrs=comments_tab,
              on_click=emit(SelectDocumentPanel(CommentsPanel)),
              [
                span(@i18n.text(language, "comments.title")),
                if unresolved > 0 {
                  span(
                    class="document-panel-count",
                    attrs=Attrs::build().aria_hidden("true"),
                    unresolved.to_string(),
                  )
                } else {
                  nothing
                },
              ],
            ),
            if can_share {
              button(
                type_="button",
                class="document-panel-option",
                attrs=Attrs::build().aria_pressed(
                  (state.panel is SharingPanel).to_string(),
                ),
                on_click=emit(SelectDocumentPanel(SharingPanel)),
                @i18n.text(language, "share.action"),
              )
            } else {
              nothing
            },
          ],
        ),
        button(
          type_="button",
          class="icon-button comment-close ui-bottom-sheet-dismiss",
          on_click=emit(CloseComments),
          attrs=Attrs::build().aria_label(close).data_set("tooltip", close),
          icon("close"),
        ),
      ]),
      match state.panel {
        OutlinePanel => outline
        SharingPanel => share
        CommentsPanel =>
          div(class="comments-body", [
            if !state.load_error.is_empty() {
              div(class="comment-panel-notice", [
                p(
                  attrs=Attrs::build().role("status"),
                  @i18n.text(language, state.load_error),
                ),
                if state.load_error == "comments.loadFailed" {
                  button(
                    type_="button",
                    class="text-button",
                    disabled=state.loading,
                    on_click=emit(RefreshComments),
                    @i18n.text(language, "save.retry"),
                  )
                } else {
                  nothing
                },
              ])
            } else if state.loading &&
              state.page is None &&
              state.detail is None {
              p(
                class="comment-panel-status",
                attrs=Attrs::build().role("status"),
                @i18n.text(language, "comments.loading"),
              )
            } else {
              nothing
            },
            if !state.post_error.is_empty() {
              p(
                class="comment-panel-notice",
                attrs=Attrs::build().role("alert"),
                @i18n.text(language, state.post_error),
              )
            } else {
              nothing
            },
            match state.mode {
              BrowseComments =>
                comment_list_view(state, id, language, can_edit, emit)
              ReadThread(_) =>
                comment_thread_view(
                  state, id, language, can_edit, live, has_range, emit,
                )
              WriteComment => {
                let target = state.new_draft.target
                let status = comment_target_status(target, live, session)
                @html.fragment([
                  button(
                    type_="button",
                    class="text-button comment-back",
                    disabled=state.posting,
                    on_click=emit(CommentList),
                    [icon("back"), span(@i18n.text(language, "comments.back"))],
                  ),
                  if target is Some(target) {
                    div(class="comment-source", [
                      @html.blockquote(class="comment-quote", target.quote),
                      button(
                        type_="button",
                        class="text-button",
                        disabled=state.posting,
                        on_click=emit(RemoveCommentTarget),
                        @i18n.text(language, "comments.useDocument"),
                      ),
                    ])
                  } else {
                    nothing
                  },
                  comment_composer(state, id, language, true, status, emit),
                ])
              }
            },
          ])
      },
      toasts,
    ],
  )
}
