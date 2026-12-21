///|
fn comment_field_component(
  state : @rabbita.Val[Comments],
  panel : String,
  document : String,
  owner : String,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
  emit : @rabbita.Emit[CommentMsg],
) -> @rabbita.Val[@html.Html] {
  state.switch_by(by=state => state.composer_key(), initial => {
    let slot = initial.composer()
    if slot.is_empty() {
      return @rabbita.Val::constant(nothing)
    }
    let compose = initial.mode is WriteComment
    let key = initial.composer_key()
    let id = panel + "-composer-" + key.replace_all(old=":", new="-")
    let field = state
      .map(state => state.posting)
      .map2(language, (posting, language) => {
        (
          @i18n.text(
            language,
            if compose {
              "comments.write"
            } else {
              "comments.reply"
            },
          ),
          @i18n.text(
            language,
            if compose {
              "comments.writePlaceholder"
            } else {
              "comments.replyPlaceholder"
            },
          ),
          posting,
        )
      })
    let attrs = fn() {
      Attrs::build()
      .data_set("comment-focus", "input")
      .on_blur(event => {
        if compose ||
          event
          .related_target()
          .bind(target => target.to_element())
          .bind(element => element.closest(".comment-composer"))
          is Some(_) {
          @rabbita.none
        } else if comment_pointer_in_card(event) {
          @cmd.custom_cmd(scheduler => {
            after_comment_pointer_end(event, () => {
              scheduler.add(emit(ReplyComposerBlurred(key)))
            })
          })
        } else {
          emit(ReplyComposerBlurred(key))
        }
      })
    }
    let limit = 4000
    if !@browser.supported() {
      return state.view2(field, (state, field) => {
        @html.textarea(
          id~,
          value=state.active_draft().text,
          placeholder=field.1,
          read_only=field.2,
          rows=2,
          maxlength=limit,
          attrs=attrs().aria_label(field.0),
          on_input=emit.map(text => {
            let blocks = text
              .split("\n")
              .to_array()
              .mapi((index, part) => {
                @core.Block::paragraph("b\{index}", part.to_owned())
              })
            CommentInput(key, { blocks, })
          }),
          nothing,
        )
      })
    }
    let (view, editor_state, read, group) = @browser.mention_field(
      id,
      initial.active_draft().document,
      limit,
      field,
      language.map(language => {
        (
          @i18n.text(language, "editor.adjustSelectionStart"),
          @i18n.text(language, "editor.adjustSelectionEnd"),
        )
      }),
      attrs,
      emit.map(document => CommentInput(key, document)),
    )
    let picker_state = editor_state.map2(state.map(state => state.posting), (
      view,
      posting,
    ) => { ..view, read_only: posting, })
    let (picker, _) = mention_picker(
      id,
      picker_state,
      read,
      group,
      @rabbita.none,
      _ => None,
      document,
      owner,
      language,
      expired,
      comment_limit=limit,
    )
    view.view2(picker, (view, picker) => @html.fragment([view, picker]))
  })
}
