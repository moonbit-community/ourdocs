///|
enum LiveMsg {
  RefreshLive
  LiveTick
  RetryLive
  ContributorsLoaded(Response)
}

///|
suberror LiveBinding {
  LiveBinding(LiveProvider, @rabbita.Emit[LiveMsg])
}

///|
extern "js" fn checkpoint_on_hide(checkpoint : () -> Unit) -> () -> Unit =
  #|(checkpoint) => {
  #|  const onVisibility = () => { if (document.hidden) checkpoint(); };
  #|  document.addEventListener('visibilitychange', onVisibility);
  #|  return () => document.removeEventListener('visibilitychange', onVisibility);
  #|}

///|
fn load_live_binding(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is LiveBinding(provider, emit) else { return None }
  let mut tagger = emit
  provider.start(() => scheduler.add(tagger(RefreshLive)))
  let stop_checkpoint = checkpoint_on_hide(() => provider.checkpoint())
  let update_save = listen_update_save(() => {
    provider.checkpoint()
    if provider.ready {
      provider.flush()
    } else {
      provider.retry()
    }
  })
  Some({
    unload: _ => {
      stop_update_save(update_save)
      stop_checkpoint()
      provider.destroy()
    },
    update_tagger: payload => {
      if payload is LiveBinding(_, updated) {
        tagger = updated
      }
    },
  })
}

///|
fn mounted_document_editor(
  data : DocumentData,
  language : @rabbita.Val[String],
  on_saved : @rabbita.Emit[(String, String)],
  metadata_changed : @rabbita.Emit[Document],
  active : @rabbita.Val[Bool],
  focus_new : Ref[String?],
  owner : String,
  records : DraftBundle,
  access_lost : @rabbita.Cmd,
  fragment : @rabbita.Val[(String, Int32, Array[SearchFragment])],
  expired : @rabbita.Cmd,
  export_emit : @rabbita.Emit[ExportMsg],
  panel_memory : DocumentPanelMemory,
) -> @rabbita.Val[WorkspacePage] {
  let initial = try {
    if data.content.schema_version < 1 ||
      data.content.schema_version >
      @sync.schema_capability(@sync.attachment_capabilities) {
      fail("Incompatible document schema")
    }
    @base64.decode(data.content.state)
  } catch {
    _ =>
      return language.map(language => {
        workspace_page(failure_view(language, "server", @nav.load(pathname())))
      })
  }
  let replica = client_id()
  let session = match @collab.Session::join(client_id=replica, initial) {
    Ok(session) => session
    Err(_) =>
      return language.map(language => {
        workspace_page(failure_view(language, "server", @nav.load(pathname())))
      })
  }
  let key = "document:\{encoded(data.document.id)}:\{replica}"
  let read_only = !data.can_edit()
  if read_only {
    session.dispatch(SetReadOnly(true))
  }
  let (restored, invalid) = restore_body(session, records.bodies)
  let provider = LiveProvider::new(session, key, data.document.id, data.content)
  provider.read_only = read_only
  provider.owner = owner
  if data.contributors is Some(contributors) {
    provider.view = { ..provider.view, contributors, }
  }
  provider.draft_key = local_prefix("body", owner, data.document.id) +
    document_request_id()
  provider.recovered = restored
  provider.recovery_error = records.failed || invalid
  if !restored.is_empty() {
    provider.generation = 1
    provider.local_generation = 1
  }
  let (saved, emit) = @rabbita.create_state_with_init(
    init=_ => (provider.view, @rabbita.none),
    update=(previous, message, emit) => {
      match message {
        LiveTick => provider.tick()
        RetryLive =>
          if provider.ready {
            provider.flush()
          } else {
            provider.retry()
          }
        RefreshLive => ()
        ContributorsLoaded(response) => {
          provider.contributors_loading = false
          if response.status == 200 {
            try {
              let contributors : DocumentContributors = @json.from_json(
                response.data,
              )
              if contributors.version >= provider.view.contributors.version {
                provider.view = { ..provider.view, contributors, }
              }
            } catch {
              _ => ()
            }
          }
        }
      }
      let current = provider.view
      let save_status = if current.error == "save.access" &&
        previous.error != current.error {
        access_lost
      } else if current.updated_at != previous.updated_at {
        on_saved((data.document.id, current.updated_at))
      } else {
        @rabbita.none
      }
      let contributors = if provider.ready &&
        current.contributors.version < provider.contributors_version &&
        !provider.contributors_loading &&
        clock_ms() >= provider.contributors_retry_at {
        provider.contributors_loading = true
        provider.contributors_retry_at = clock_ms() + 5000.0
        request(
          "/api/documents/\{encoded(data.document.id)}/contributors",
          "GET",
          Json::null(),
          emit.map(response => ContributorsLoaded(response)),
          owner~,
        )
      } else {
        @rabbita.none
      }
      (current, @rabbita.batch([save_status, contributors]))
    },
    subscriptions=(_, emit) => {
      @sub.batch([
        @sub.every(100, emit(LiveTick)),
        @sub.custom_sub(
          key,
          Local,
          LiveBinding(provider, emit),
          @sub.SubLoader(load_live_binding),
        ),
      ])
    },
  )
  let (images, image_sources, image_emit, image_notice) = image_component(
    session,
    data.document.id,
    owner,
    language,
    data.image_dimensions.unwrap_or(Map([])),
  )

  let (attachment_emit, render_attachment, attachment_chrome) = attachment_component(
    images, image_emit, language,
  )
  let active_editor : Ref[@browser.Editor?] = { val: None, }
  let (metadata, set_metadata) = @rabbita.create_variable(data.document)
  let (title, title_state, open_title_at_end) = document_title_component(
    data.document,
    language,
    @cmd.Emit(document => {
      local_write(
        "put",
        cache_key(owner, "/api/document-metadata/" + encoded(document.id)),
        @json.ToJson::to_json(document).stringify(),
        _ => (),
      )
      @rabbita.batch([set_metadata(_ => document), metadata_changed(document)])
    }),
    owner,
    records.titles,
    records.failed,
    () => {
      guard active_editor.val is Some(editor) else { return @rabbita.none }
      let doc = (editor.read)().document
      match doc.blocks.get(0) {
        Some(block) =>
          @rabbita.batch([
            (editor.dispatch)(
              InsertBlock({
                reference: block.id(),
                kind: Paragraph,
                after: false,
                quoted: false,
              }),
            ),
            editor.focus,
          ])
        None => editor.focus
      }
    },
  )
  let foreground = active.switch_by(
    active => {
      if !active {
        session.set_focused(false)
        active_editor.val = None
        images.editor_id = ""
        return @rabbita.Val::constant(workspace_page(nothing))
      }
      let editor = @browser.create(
        session,
        mermaid_labels=@editor_ui.mermaid_labels(language),
        mermaid_picker=@editor_ui.mermaid_layout_picker,
        images=image_sources,
        render_attachment~,
        drop_files=(destination, files) => {
          attachment_emit(DropFiles(destination, files))
        },
        clipboard_image=attachment => {
          Some(@browser.ClipboardImageRequest::{
            path: images.path(attachment, "/image"),
            owner,
          })
        },
        image_labels=language.map(language => {
          loading: @i18n.text(language, "image.loading"),
          uploading: @i18n.text(language, "image.uploading"),
          processing: @i18n.text(language, "image.processing"),
          failed: @i18n.text(language, "image.failed"),
          retry: @i18n.text(language, "action.retry"),
          view: @i18n.text(language, "image.viewer.open"),
          download: @i18n.text(language, "image.download"),
        }),
        choose_image=block => image_emit(PickImage(block)),
        paste_rich_images=(placement, fragment, files) => {
          image_emit(PasteClipboardImages(placement, fragment, files))
        },
        image_action=(id, kind) => image_emit(ImageEvent("", id, kind)),
        code_language=language.map(language => {
          @i18n.text(language, "editor.codeLanguage")
        }),
        code_language_renderer=@editor_ui.code_language_picker(language),
        code_display_options=@editor_ui.code_display_options(language),
        code_view_labels=language.map(language => {
          filename: @i18n.text(language, "editor.codeFilename"),
          settings: @i18n.text(language, "editor.codeSettings"),
          line_numbers: @i18n.text(language, "editor.codeLineNumbers"),
          bracket_matching: @i18n.text(language, "editor.codeBracketMatching"),
          limit_height: @i18n.text(language, "editor.codeLimitHeight"),
          resize_height: @i18n.text(language, "editor.codeResizeHeight"),
        }),
        copy_code=language.map(language => {
          @i18n.text(language, "editor.copyCode")
        }),
        code_copy_button=@editor_ui.code_copy_button,
        copy_feedback=language.map(language => {
          copied: @i18n.text(language, "editor.codeCopied"),
          failed: @i18n.text(language, "editor.codeCopyFailed"),
        }),
        word_wrap=language.map(language => {
          @i18n.text(language, "editor.codeWordWrap")
        }),
        plain_text=language.map(language => {
          @i18n.text(language, "editor.plainText")
        }),
        continue_writing=language.map(language => {
          @i18n.text(language, "editor.continueWriting")
        }),
        table_labels=language.map(language => {
          table: @i18n.text(language, "editor.table"),
          select_table: @i18n.text(language, "editor.tableSelectAll"),
          row: @i18n.text(language, "editor.tableRow"),
          column: @i18n.text(language, "editor.tableColumn"),
          resize: @i18n.text(language, "editor.tableResizeColumn"),
          resize_row: @i18n.text(language, "editor.tableResizeRow"),
          insert_row: @i18n.text(language, "editor.tableInsertRow"),
          insert_column: @i18n.text(language, "editor.tableInsertColumn"),
          cell: @i18n.text(language, "editor.tableSelectCell"),
        }),
        table_block_actions=language.map(language => {
          @i18n.text(language, "editor.blockActions")
        }),
        table_fill_column_label=language.map(language => {
          @i18n.text(language, "editor.tableColumnUsesRemainingWidth")
        }),
        todo_due_badge=@editor_ui.todo_due_badge(language),
        todo_label=language.map(language => {
          @i18n.text(language, "editor.todoCheckbox")
        }),
        paragraph_placeholder=language.map(language => {
          @i18n.text(language, "editor.writingHint")
        }),
        heading_fold_labels=language.map(language => {
          collapse: @i18n.text(language, "editor.collapseSection"),
          expand: @i18n.text(language, "editor.expandSection"),
        }),
        selection_handle_labels=language.map(language => {
          (
            @i18n.text(language, "editor.adjustSelectionStart"),
            @i18n.text(language, "editor.adjustSelectionEnd"),
          )
        }),
        label=language.map(language => @i18n.text(language, "save.body")),
        unsupported=language.map(language => {
          @i18n.text(language, "editor.unsupported")
        }),
        backspace_at_start=() => {
          if read_only {
            @rabbita.none
          } else {
            open_title_at_end
          }
        },
      )
      images.editor_id = editor.id
      active_editor.val = Some(editor)
      let (initial_focus, _) = @rabbita.create_state_with_init(
        init=_ => {
          let focus = focus_new.val == Some(data.document.id) && !read_only
          if focus {
            focus_new.val = None
          }
          ((), if focus { editor.focus } else { @rabbita.none })
        },
        update=(value, _ : Unit, _) => (value, @rabbita.none),
        subscriptions=(_, _) => {
          @sub.custom_sub(
            "document-presence",
            Local,
            PresenceBinding,
            @sub.SubLoader(load_presence_binding),
          )
        },
      )
      let (panel_triggers, compact_actions, panel, comment_selection) = document_panel_component(
        data,
        editor,
        session,
        saved,
        language,
        owner,
        fragment.map(target => document_fragment(target, "comment-")),
        expired,
        panel_memory,
      )
      let (picker, mention) = if read_only {
        (@rabbita.Val::constant(nothing), None)
      } else {
        let (picker, open) = mention_picker(
          editor.id,
          editor.state,
          editor.read,
          editor.group,
          editor.focus,
          target => target.resolve(editor),
          data.document.id,
          owner,
          language,
          expired,
        )
        (picker, Some(open))
      }
      let component = @editor_ui.view(
        editor,
        language,
        comment=if read_only { None } else { Some(comment_selection) },
        mention~,
      )
      let jump = mention_jump(
        editor.id,
        fragment.map(target => document_fragment(target, "mention-")),
        language,
        saved,
      )
      let block_jump = search_block_jump(editor, fragment)
      let setup = initial_focus.map2(block_jump, (_, _) => ())
      let body = component.view6(
        setup,
        image_notice,
        attachment_chrome,
        picker,
        jump,
        (view, _, notice, attachments, picker, jump) => {
          div(class="document-editing", [
            notice, attachments, jump, view, picker,
          ])
        },
      )
      let summary = saved.map3(editor.state, title_state, (saved, view, title) => {
        document_save_status(saved, view.composing, title)
      })
      let export_pending = saved.map3(editor.state, title_state, (
        saved,
        view,
        title,
      ) => {
        !read_only &&
        (
          saved.dirty ||
          saved.busy ||
          view.composing ||
          title.pending() ||
          title.composing
        )
      })
      let people = saved.map(saved => online_people(saved, owner))
      let panel_triggers = panel_triggers.view4(
        compact_actions,
        language,
        people,
        (triggers, compact, language, people) => {
          let label = @i18n.text(language, "documents.actions")
          @html.fragment([
            triggers,
            presence_view(data.document.id, people, language, owner),
            workspace_actions_menu(
              "reader-actions",
              label,
              label,
              [
                ..compact,
                document_info_action(data.document.id, language),
                export_menu_action(
                  data.document.id,
                  "reader-actions-trigger",
                  language,
                  export_emit,
                ),
              ],
              trigger_class="icon-button reader-actions-trigger",
            ),
          ])
        },
      )
      let tools_id = editor.id + "-paper-tools"
      let heading_visibility = document_heading_visibility(tools_id)
      let docked = heading_visibility.map(value => value.0)
      let tool_count = if data.access is Some({ can_share: true, .. }) {
        4
      } else {
        3
      }
      let paper_tools = panel_triggers.view3(docked, people, (
        tools,
        docked,
        people,
      ) => {
        let peers = people.filter(person => person.id != owner).length()
        div(
          id=tools_id,
          class="document-paper-tools",
          attrs=Attrs::build()
            .data_set("document-toolbar", tools_id)
            .style("--document-tool-count", tool_count.to_string())
            .style("--document-presence-slots", peers.min(4).to_string())
            .style(
              "--document-presence-gap",
              if peers > 0 {
                "18px"
              } else {
                "0px"
              },
            ),
          if docked {
            nothing
          } else {
            tools
          },
        )
      })
      let topbar_tools = panel_triggers.view3(docked, saved, (
        tools,
        docked,
        saved,
      ) => {
        if docked && !(data.shared_only() && saved.error == "save.access") {
          div(
            class="topbar-document-tools",
            attrs=Attrs::build().data_set("document-toolbar", tools_id),
            tools,
          )
        } else {
          nothing
        }
      })
      let shortcut = if read_only {
        language.view(_ => nothing)
      } else {
        save_shortcut_component(summary, language, data.document.id).view2(
          save_failure_component(
            summary,
            saved,
            language,
            data.document.id,
            emit(RetryLive),
          ),
          (_, _) => nothing,
        )
      }
      let status = summary.view3(language, saved, (status, language, saved) => {
        div(
          class="document-savebar",
          attrs=Attrs::build().data_set("save-summary", status.kind),
          [
            span(
              class="document-save-status",
              attrs=Attrs::build()
                .role("status")
                .aria_live("polite")
                .tabindex(0)
                .data_set("connection-status", saved.connection)
                .data_set("save-status", status.kind)
                .data_set(
                  "body-save-status",
                  if !saved.error.is_empty() {
                    "error"
                  } else if saved.busy {
                    "saving"
                  } else if saved.dirty {
                    "unsaved"
                  } else {
                    "saved"
                  },
                )
                .data_set("body-local-status", saved.local_status)
                .data_set("tooltip", @i18n.text(language, status.detail)),
              [icon(status.icon), span(@i18n.text(language, status.label))],
            ),
          ],
        )
      })
      let locale = language.view(language => {
        set_leave_message(@i18n.text(language, "save.leave"))
        nothing
      })
      let card = mention_profile_card(
        editor.id,
        data.document.id,
        owner,
        language,
      )
      let body = body.view4(locale, shortcut, card, (body, _, _, card) => {
        div([body, card])
      })
      let heading = if read_only {
        metadata
        .view(doc => @html.h1(doc.title))
        .map2(metadata, (title, doc) => (title, doc))
      } else {
        title.map2(metadata, (title, doc) => (title, doc))
      }
      let content = body.view7(
        status,
        language,
        saved,
        heading,
        paper_tools,
        panel,
        (body, status, language, saved, heading, paper_tools, panel) => {
          if data.shared_only() && saved.error == "save.access" {
            return failure_view(language, "missing", @nav.load(pathname()))
          }
          let (title, doc) = heading
          div(class="reading-area", [
            article(class="document-paper", [
              header(
                class="document-heading",
                attrs=Attrs::build().id("document-heading").tabindex(-1),
                [
                  div(
                    class="document-page-title",
                    attrs=Attrs::build().tabindex(-1),
                    title,
                  ),
                  div(class="document-heading-details", [
                    div(class="document-meta", [
                      div(class="document-meta-text", [
                        span(
                          class="document-byline",
                          @i18n.text(language, "reader.updated", params={
                            "date": short_date(
                              if doc.updated_at > saved.updated_at {
                                doc.updated_at
                              } else {
                                saved.updated_at
                              },
                              @i18n.locale(language).tag,
                            ),
                          }),
                        ),
                        if read_only {
                          span(class="document-read-only", [
                            icon("lock"),
                            span(@i18n.text(language, "share.viewer")),
                          ])
                        } else {
                          status
                        },
                      ]),
                    ]),
                    paper_tools,
                  ]),
                ],
              ),
              body,
            ]),
            panel,
            document_info_view(
              data.document.id,
              doc,
              saved.contributors,
              language,
              owner,
            ),
          ])
        },
      )
      content.map5(export_pending, topbar_tools, heading_visibility, saved, (
        content,
        pending,
        document_tools,
        visibility,
        saved,
      ) => {
        content,
        pending_export: if pending {
          Some(data.document.id)
        } else {
          None
        },
        document_tools,
        document_loading: false,
        show_document_breadcrumb: !visibility.1 &&
        !(data.shared_only() && saved.error == "save.access"),
        document_panel_available: !(data.shared_only() &&
        saved.error == "save.access"),
      })
    },
    by=active => active.to_string(),
  )
  foreground.map4(saved, title_state, image_sources, (page, _, _, _) => page)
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
extern "js" fn has_unsaved() -> Bool =
  #|() => [...(window[Symbol.for('ourdocs.unsaved')]?.values() || [])].some(Boolean)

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
