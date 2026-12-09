///|
fn comment_message_view(
  message : CommentMessage,
  language : String,
  is_card_heading~ : Bool = false,
) -> @html.Html {
  let author = if message.author.is_empty() {
    @i18n.text(language, "inbox.formerMember")
  } else {
    message.author
  }
  let locale = @i18n.locale(language).tag
  let time_attrs = Attrs::build()
    .tabindex(0)
    .attribute("datetime", message.created_at)
    .data_set("tooltip", comment_absolute_time(message.created_at, locale))
  let author_attrs = match message.author_id {
    Some(id) => {
      let attrs = Attrs::build().data_set("comment-author", id)
      if is_card_heading {
        attrs
      } else {
        attrs.tabindex(0)
      }
    }
    None => Attrs::build()
  }
  span(class="comment-message", [
    span(class="comment-byline", [
      span(class="comment-author", attrs=author_attrs, [
        presence_avatar({
          id: message.author_id.unwrap_or(message.author),
          name: author,
          color: None,
          windows: 1,
        }),
        @html.strong(author),
      ]),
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
  state : Comments,
  id : String,
  resolved : Bool,
  language : String,
  can_edit : Bool,
  live : LiveView,
  ranges : Set[String],
  anchor_order : Map[String, Int32],
  emit : @rabbita.Emit[CommentMsg],
) -> @html.Html {
  let (page, cursor) = if resolved {
    (state.resolved.page, state.resolved.cursor)
  } else {
    (state.page, state.cursor)
  }
  let summaries = page.map(page => page.threads).unwrap_or([])
  let selected = state.selected()
  let by_id = Map([])
  for thread in summaries {
    if selected != Some(thread.id) ||
      state.card(thread.id).detail
      .map(detail => detail.thread.resolved)
      .unwrap_or(resolved) ==
      resolved {
      by_id[thread.id] = thread
    }
  }
  let visible = Set::from_array(state.visible_threads)
  let ids : Map[String, Unit] = Map([])
  for id in by_id.keys() {
    ids[id] = ()
  }
  if !resolved {
    for id in state.visible_threads {
      if !(state.card(id).detail is Some({ thread: { resolved: true, .. }, .. })) {
        ids[id] = ()
      }
    }
  }
  if selected is Some(id) && state.thread_resolved(id) == resolved {
    ids[id] = ()
  }
  let empty = if page is Some(_) && by_id.is_empty() {
    if !cursor.is_empty() {
      "comments.emptyPage"
    } else if resolved {
      "comments.emptyResolved"
    } else if ids.is_empty() {
      "comments.emptyOpen"
    } else {
      ""
    }
  } else {
    ""
  }
  let rows : Map[String, @html.Html] = Map([])
  let ordered = ids.keys().to_array().mapi((index, thread) => (index, thread))
  ordered.sort_by((a, b) => {
    let first = anchor_order.get(a.1).unwrap_or(2147483647)
    let second = anchor_order.get(b.1).unwrap_or(2147483647)
    if first == second {
      a.0.compare(b.0)
    } else {
      first.compare(second)
    }
  })
  for (_, thread) in ordered {
    let in_view = !resolved && visible.contains(thread)
    rows[thread] = @html.li(
      class="comment-card",
      attrs=Attrs::build()
        .tabindex(-1)
        .data_set("comment-thread", thread)
        .data_set("comment-active", (selected == Some(thread)).to_string())
        .data_set(
          "comment-motion",
          state.animated_threads.contains(thread).to_string(),
        )
        .data_set("comment-on-page", by_id.contains(thread).to_string())
        .data_set("comment-in-view", in_view.to_string()),
      comment_card_view(
        state,
        id,
        thread,
        by_id.get(thread),
        in_view,
        language,
        can_edit,
        live,
        ranges.contains(thread) || anchor_order.contains(thread),
        emit,
      ),
    )
  }
  @html.fragment([
    if rows.is_empty() {
      nothing
    } else {
      @html.ul(class="comment-list", rows)
    },
    if empty.is_empty() {
      nothing
    } else {
      p(class="comment-empty", @i18n.text(language, empty))
    },
  ])
}

///|
fn comment_list_view(
  state : Comments,
  id : String,
  language : String,
  can_edit : Bool,
  live : LiveView,
  ranges : Set[String],
  anchor_order : Map[String, Int32],
  target_status : String,
  emit : @rabbita.Emit[CommentMsg],
) -> @html.Html {
  let resolved = state.resolved
  let resolved_count = state.summary.resolved_count
  let has_resolved = resolved_count.unwrap_or(
      if resolved.page is Some(page) &&
        (!page.threads.is_empty() || !resolved.cursor.is_empty()) {
        1
      } else {
        0
      },
    ) >
    0 ||
    (state.selected() is Some(id) && state.thread_resolved(id))
  @html.fragment([
    comment_list_page(
      state, id, false, language, can_edit, live, ranges, anchor_order, emit,
    ),
    comment_pagination(
      state.cursor,
      state.page.bind(page => page.next),
      language,
      state.loading || state.posting,
      emit.map(cursor => CommentCursor(cursor)),
    ),
    if can_edit {
      comment_new_card(state, id, language, target_status, emit)
    } else {
      nothing
    },
    if has_resolved {
      @html.details(
        id=id + "-resolved",
        class="comment-resolved",
        open=resolved.expanded,
        [
          @html.summary(
            class="comment-resolved-trigger",
            attrs=(if resolved_count is Some(count) {
              Attrs::build().attribute(
                "aria-description",
                @i18n.text(language, "comments.resolvedCount", count~),
              )
            } else {
              Attrs::build()
            }).on_click(event => {
              event.prevent_default()
              emit(ResolvedCommentsToggled(!resolved.expanded))
            }),
            [
              icon("chevron-down"),
              span(@i18n.text(language, "comments.resolvedSection")),
              if resolved_count is Some(count) {
                span(
                  class="document-panel-count",
                  attrs=Attrs::build().aria_hidden("true"),
                  count.to_string(),
                )
              } else {
                nothing
              },
            ],
          ),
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
            state, id, true, language, can_edit, live, ranges, anchor_order, emit,
          ),
          comment_pagination(
            resolved.cursor,
            resolved.page.bind(page => page.next),
            language,
            resolved.loading || state.posting,
            emit.map(cursor => ResolvedCommentsCursor(cursor)),
          ),
        ],
      )
    } else {
      nothing
    },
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
  resolve_action~ : @html.Html = nothing,
  reply_thread~ : String = "",
) -> @html.Html {
  let draft = state.active_draft()
  @html.form(class="comment-composer", on_submit=emit(SubmitComment), [
    label(
      for_=id + "-input",
      class="sr-only",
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
      rows=2,
      placeholder=@i18n.text(
        language,
        if compose {
          "comments.writePlaceholder"
        } else {
          "comments.replyPlaceholder"
        },
      ),
      maxlength=4000,
      read_only=state.posting,
      attrs=Attrs::build()
        .data_set("comment-focus", "input")
        .on_blur(event => {
          if compose ||
            event
            .related_target()
            .bind(target => target.to_element())
            .bind(element => element.closest(".comment-composer"))
            is Some(_) {
            @rabbita.none
          } else if comment_text_pointer_in_card(event) {
            @cmd.custom_cmd(
              scheduler => {
                after_comment_pointer_end(() => {
                  scheduler.add(emit(ReplyComposerBlurred(reply_thread)))
                })
              },
              kind=@cmd.after_render,
            )
          } else {
            emit(ReplyComposerBlurred(reply_thread))
          }
        }),
      on_input=emit.map(value => CommentInput(value)),
      nothing,
    ),
    div(class="comment-compose-actions", [
      resolve_action,
      button(
        type_="button",
        class="text-button comment-reply-cancel",
        disabled=state.posting,
        on_click=emit(if compose { CloseNewComment } else { CloseCommentReply }),
        @i18n.text(language, "action.cancel"),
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
            "comments.sendReply"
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
fn comment_new_card(
  state : Comments,
  id : String,
  language : String,
  target_status : String,
  emit : @rabbita.Emit[CommentMsg],
) -> @html.Html {
  let editing = state.mode is WriteComment
  div(
    class="comment-card comment-new-card",
    attrs=Attrs::build().data_set("comment-active", editing.to_string()),
    [
      if editing {
        @html.fragment([
          if state.new_draft.target is Some(target) {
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
          if state.post_error.is_empty() {
            nothing
          } else {
            p(
              class="comment-panel-notice",
              attrs=Attrs::build().role("alert"),
              @i18n.text(language, state.post_error),
            )
          },
          comment_composer(state, id, language, true, target_status, emit),
        ])
      } else {
        button(
          type_="button",
          class="comment-row comment-new",
          disabled=state.posting,
          attrs=Attrs::build().data_set("comment-focus", "new"),
          on_click=emit(NewComment(false)),
          [
            icon("plus"),
            span(
              @i18n.text(
                language,
                if state.new_draft.message.text.trim().is_empty() {
                  "comments.new"
                } else {
                  "comments.continueDraft"
                },
              ),
            ),
          ],
        )
      },
    ],
  )
}

///|
fn comment_card_view(
  state : Comments,
  panel_id : String,
  id : String,
  summary : CommentThread?,
  in_view : Bool,
  language : String,
  can_edit : Bool,
  live : LiveView,
  has_range : Bool,
  emit : @rabbita.Emit[CommentMsg],
) -> @html.Html {
  let selected = state.selected() == Some(id)
  let expanded = selected || (in_view && !state.collapsed_threads.contains(id))
  let card = state.card(id)
  let thread = match (summary, card.detail) {
    (Some(thread), _) => Some(thread)
    (None, Some(detail)) => Some(detail.thread)
    _ => None
  }
  let card_id = panel_id + "-card-" + id
  let replying = selected && state.replying
  let activate = if selected {
    emit(CloseCommentCard(id))
  } else {
    emit(
      OpenComment(
        id,
        CommentListRow(thread.map(thread => thread.resolved).unwrap_or(false)),
      ),
    )
  }
  let on_message_click = event => {
    if click_selects_comment_text(event) {
      @rabbita.none
    } else {
      activate
    }
  }
  let show_replies = expanded &&
    (card.detail is Some(_) || !card.error.is_empty())
  let disclosure = Attrs::build().data_set("expanded", show_replies.to_string())
  let disclosure = if show_replies {
    disclosure
  } else {
    disclosure.attribute("inert", "")
  }
  @html.fragment([
    if thread is Some(thread) {
      let reply_count = thread.reply_count.max(
        card.detail.map(detail => detail.thread.reply_count).unwrap_or(0),
      )
      div(
        class="comment-row",
        attrs=Attrs::build()
          .role("button")
          .tabindex(0)
          .on_click(on_message_click)
          .on_keydown(event => {
            if event.is_composing() ||
              event.get_default_prevented() ||
              !comment_heading_key_target(event) ||
              (event.key() != "Enter" && event.key() != " ") {
              return @rabbita.none
            }
            event.prevent_default()
            if event.repeat() {
              @rabbita.none
            } else {
              activate
            }
          })
          .data_set("comment-focus", "thread")
          .aria_controls(card_id)
          .aria_current(selected.to_string())
          .aria_expanded(expanded.to_string()),
        [
          if !thread.quote.is_empty() {
            let attrs = Attrs::build().data_set("tooltip", thread.quote)
            let attrs = if thread.target is Some(target) {
              attrs
              .data_set("comment-range-preview", has_range.to_string())
              .on_mouseenter(_ => {
                emit(
                  PreviewCommentQuote({
                    id,
                    target,
                    document_revision: thread.document_revision,
                  }),
                )
              })
              .on_mouseleave(_ => emit(ClearCommentQuote(id)))
            } else {
              attrs
            }
            span(class="comment-card-quote", [
              span(class="comment-list-quote", attrs~, thread.quote),
            ])
          } else {
            nothing
          },
          comment_message_view(thread.root, language, is_card_heading=true),
          if reply_count > 0 {
            span(
              class="comment-reply-summary",
              attrs=Attrs::build().aria_hidden(expanded.to_string()),
              span(
                class="comment-reply-count",
                @i18n.text(language, "comments.replyCount", count=reply_count),
              ),
            )
          } else {
            nothing
          },
        ],
      )
    } else {
      nothing
    },
    div(class="comment-card-expansion", attrs=disclosure, [
      div(id=card_id, class="comment-card-detail", [
        if !card.error.is_empty() {
          div(class="comment-panel-notice", [
            p(
              attrs=Attrs::build().role("status"),
              @i18n.text(language, card.error),
            ),
            if card.error == "comments.loadFailed" {
              button(
                type_="button",
                class="text-button",
                on_click=emit(CommentCardCursor(id, card.cursor)),
                @i18n.text(language, "save.retry"),
              )
            } else {
              nothing
            },
          ])
        } else {
          nothing
        },
        if card.detail is Some(detail) {
          let thread = detail.thread
          @html.fragment([
            if thread.target is Some(_) && !has_range {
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
            @html.ul(
              class="comment-messages",
              detail.replies.map(message => {
                @html.li(
                  attrs=Attrs::build().on_click(on_message_click),
                  comment_message_view(message, language),
                )
              }),
            ),
            comment_pagination(
              card.cursor,
              detail.next,
              language,
              card.loading || state.posting,
              emit.map(cursor => CommentCardCursor(id, cursor)),
            ),
            if can_edit {
              let resolve = button(
                type_="button",
                class="text-button comment-resolve",
                disabled=state.posting || card.loading,
                on_click=emit(SetCommentResolved(id, !thread.resolved)),
                @i18n.text(
                  language,
                  if thread.resolved {
                    "comments.reopen"
                  } else {
                    "comments.resolve"
                  },
                ),
              )
              if replying && !thread.resolved {
                @html.fragment([
                  if state.post_error.is_empty() {
                    nothing
                  } else {
                    p(
                      class="comment-panel-notice",
                      attrs=Attrs::build().role("alert"),
                      @i18n.text(language, state.post_error),
                    )
                  },
                  comment_composer(
                    state,
                    card_id,
                    language,
                    false,
                    "",
                    emit,
                    resolve_action=resolve,
                    reply_thread=id,
                  ),
                ])
              } else {
                div(class="comment-thread-tools", [
                  resolve,
                  if !thread.resolved {
                    button(
                      type_="button",
                      class="text-button comment-reply-trigger",
                      disabled=state.posting,
                      attrs=Attrs::build().data_set("comment-focus", "reply"),
                      on_click=emit(ReplyToComment(id)),
                      @i18n.text(
                        language,
                        if state.reply_drafts.contains(id) {
                          "comments.continueDraft"
                        } else {
                          "comments.reply"
                        },
                      ),
                    )
                  } else {
                    nothing
                  },
                ])
              }
            } else {
              nothing
            },
          ])
        } else {
          nothing
        },
      ]),
    ]),
  ])
}

///|
fn document_panel_trigger(
  id : String,
  active : DocumentPanel?,
  panel : DocumentPanel,
  language : String,
  emit : @rabbita.Emit[CommentMsg],
  compact~ : Bool = false,
  unresolved~ : Int32 = 0,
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
  let expanded = (active == Some(panel)).to_string()
  let attrs = Attrs::build().aria_controls(id).aria_expanded(expanded)
  let (attrs, dot) = if panel is CommentsPanel && unresolved > 0 {
    (
      attrs.attribute(
        "aria-description",
        @i18n.text(language, "comments.unresolvedCount", count=unresolved),
      ),
      span(
        class="comment-unresolved-dot",
        attrs=Attrs::build().aria_hidden("true"),
        nothing,
      ),
    )
  } else {
    (attrs, nothing)
  }
  if compact {
    return button(
      type_="button",
      class="document-action-item compact-document-action",
      attrs~,
      on_click=emit(ToggleDocumentPanel(panel, opener)),
      [icon(glyph), span(label), dot],
    )
  }
  button(
    id=opener,
    type_="button",
    class="icon-button " + class,
    attrs=attrs.aria_label(label).data_set("tooltip", label),
    on_click=emit(ToggleDocumentPanel(panel, opener)),
    [icon(glyph), dot],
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
  target_status : String,
  card_ranges : Set[String],
  anchor_order : Map[String, Int32],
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
    .data_set("show-comments", state.comments_open().to_string())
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
    on_cancel=emit(CloseComments),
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
              state.selected() is None {
              p(
                class="comment-panel-status",
                attrs=Attrs::build().role("status"),
                @i18n.text(language, "comments.loading"),
              )
            } else {
              nothing
            },
            if !state.post_error.is_empty() &&
              !state.replying &&
              !(state.mode is WriteComment) {
              p(
                class="comment-panel-notice",
                attrs=Attrs::build().role("alert"),
                @i18n.text(language, state.post_error),
              )
            } else {
              nothing
            },
            comment_list_view(
              state, id, language, can_edit, live, card_ranges, anchor_order, target_status,
              emit,
            ),
          ])
      },
      toasts,
    ],
  )
}
