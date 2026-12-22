///|
fn editor_panel(
  session : @collab.Session,
  title : String,
  panel_id : String,
  language : @rabbita.Val[String],
) -> @rabbita.Val[@html.Html] {
  let editor = @browser.create(
    session,
    mermaid_labels=@editor_ui.mermaid_labels(language),
    mermaid_picker=@editor_ui.mermaid_layout_picker,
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
    copy_code=language.map(language => @i18n.text(language, "editor.copyCode")),
    code_copy_button=@editor_ui.code_copy_button,
    copy_feedback=language.map(language => {
      copied: @i18n.text(language, "editor.codeCopied"),
      failed: @i18n.text(language, "editor.codeCopyFailed"),
    }),
    word_wrap=language.map(language => {
      @i18n.text(language, "editor.codeWordWrap")
    }),
    plain_text=language.map(language => @i18n.text(language, "editor.plainText")),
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
    label=language.map(language => @i18n.text(language, title)),
    unsupported=language.map(language => {
      @i18n.text(language, "editor.unsupported")
    }),
  )
  let body = @editor_ui.view(editor, language)
  editor.state.view3(language, body, (state, language, body) => {
    @html.section(
      class="editor-panel",
      attrs=@html.Attrs::build().data_set("editor-panel", panel_id),
      [
        @html.header(class="panel-header", [
          @html.div([
            @html.h2(@i18n.text(language, title)),
            @html.p(@i18n.text(language, "playground.local")),
          ]),
          @html.button(
            class="text-button",
            on_click=(editor.dispatch)(SetReadOnly(!state.read_only)),
            attrs=@html.Attrs::build().aria_pressed(
              if state.read_only {
                "true"
              } else {
                "false"
              },
            ),
            @i18n.text(
              language,
              if state.read_only {
                "playground.makeEditable"
              } else {
                "playground.makeReadOnly"
              },
            ),
          ),
        ]),
        body,
        @html.footer(class="panel-footer", [
          @html.span(
            @i18n.text(
              language,
              if state.read_only {
                "playground.readOnly"
              } else {
                "playground.writing"
              },
            ),
          ),
          @html.details([
            @html.summary(@i18n.text(language, "playground.model")),
            @html.pre(
              @html.code(state.snapshot.document.to_json().stringify(indent=2)),
            ),
          ]),
        ]),
      ],
    )
  })
}
