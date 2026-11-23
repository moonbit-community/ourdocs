///|
fn comment_message_view(
  message : CommentMessage,
  language : String,
) -> @html.Html {
  let author = if message.author.is_empty() {
    @i18n.text(language, "inbox.formerMember")
  } else {
    message.author
  }
  span(class="comment-message", [
    span(class="comment-byline", [
      @html.strong(author),
      @html.time(
        attrs=Attrs::build().attribute("datetime", message.created_at),
        notification_date(message.created_at, @i18n.locale(language).tag),
      ),
    ]),
    span(class="comment-message-text", message.text),
  ])
}

///|
fn comment_pagination(
  state : Comments,
  next : String?,
  language : String,
  emit : @rabbita.Emit[CommentMsg],
) -> @html.Html {
  if state.cursor.is_empty() && next is None {
    return nothing
  }
  div(class="comment-pages", [
    if state.cursor.is_empty() {
      nothing
    } else {
      button(
        type_="button",
        class="text-button",
        disabled=state.loading || state.posting,
        on_click=emit(CommentCursor("")),
        @i18n.text(language, "comments.newest"),
      )
    },
    if next is Some(next) {
      button(
        type_="button",
        class="text-button",
        disabled=state.loading || state.posting,
        on_click=emit(CommentCursor(next)),
        @i18n.text(language, "comments.older"),
      )
    } else {
      nothing
    },
  ])
}

///|
fn comment_list_view(
  state : Comments,
  language : String,
  emit : @rabbita.Emit[CommentMsg],
) -> @html.Html {
  @html.fragment([
    div(
      class="comment-filters",
      attrs=Attrs::build()
        .role("group")
        .aria_label(@i18n.text(language, "comments.filter")),
      [false, true].map(resolved => {
        button(
          type_="button",
          class="comment-filter",
          on_click=emit(CommentFilter(resolved)),
          attrs=Attrs::build().aria_pressed(
            (state.resolved == resolved).to_string(),
          ),
          @i18n.text(
            language,
            if resolved {
              "comments.resolved"
            } else {
              "comments.open"
            },
          ),
        )
      }),
    ),
    match state.page {
      Some(page) if page.threads.is_empty() =>
        p(
          class="comment-empty",
          @i18n.text(
            language,
            if !state.cursor.is_empty() {
              "comments.emptyPage"
            } else if state.resolved {
              "comments.emptyResolved"
            } else {
              "comments.emptyOpen"
            },
          ),
        )
      Some(page) =>
        @html.ul(
          class="comment-list",
          page.threads.map(thread => {
            @html.li(
              button(
                type_="button",
                class="comment-row",
                on_click=emit(OpenComment(thread.id, CommentListRow)),
                attrs=Attrs::build().data_set("comment-thread", thread.id),
                [
                  comment_message_view(thread.root, language),
                  if thread.target is Some(_) {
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
          }),
        )
      None => nothing
    },
    comment_pagination(
      state,
      state.page.bind(page => page.next),
      language,
      emit,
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
        if thread.target is Some(_) {
          div(class="comment-source", [
            @html.blockquote(class="comment-quote", thread.quote),
            if has_range {
              button(
                type_="button",
                class="text-button",
                on_click=emit(JumpToComment),
                @i18n.text(language, "comments.jump"),
              )
            } else {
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
        comment_pagination(state, detail.next, language, emit),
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
fn comments_dialog_view(
  state : Comments,
  id : String,
  language : String,
  can_edit : Bool,
  live : LiveView,
  session : @collab.Session,
  has_range : Bool,
  emit : @rabbita.Emit[CommentMsg],
) -> @html.Html {
  let close = @i18n.text(language, "comments.close")
  @html.dialog(
    id~,
    class="comments-dialog",
    attrs=Attrs::build().aria_labelledby(id + "-title"),
    on_close=emit.map(_ => {
      if comments_did_close(id) {
        CommentsClosed
      } else {
        RefreshComments
      }
    }),
    [
      @html.header(class="comments-header", [
        @html.h2(
          id=id + "-title",
          attrs=Attrs::build()
            .tabindex(-1)
            .attribute("autofocus", "")
            .data_set("comment-focus", "title"),
          @i18n.text(language, "comments.title"),
        ),
        if can_edit && state.mode is BrowseComments {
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
          )
        } else {
          nothing
        },
        button(
          type_="button",
          class="icon-button comment-close",
          on_click=emit(CloseComments),
          attrs=Attrs::build().aria_label(close).data_set("tooltip", close),
          icon("close"),
        ),
      ]),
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
        } else if state.loading && state.page is None && state.detail is None {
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
          BrowseComments => comment_list_view(state, language, emit)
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
      ]),
    ],
  )
}
