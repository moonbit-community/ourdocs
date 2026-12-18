///|
priv enum Msg {
  Advance
  Previous
  Pause(Bool)
}

///|
/// The host owns translated content and visibility; inactive tips own no timer.
pub fn view(
  id : String,
  messages : @rabbita.Val[Array[@html.Html]],
  active : @rabbita.Val[Bool],
  previous_label : @rabbita.Val[String],
  copy_labels : @rabbita.Val[(String, String, String)],
  interval~ : Int32 = 15000,
) -> @rabbita.Val[@html.Html] {
  active.switch_by(
    enabled => {
      if enabled {
        visible_tips(id, messages, previous_label, copy_labels, interval)
      } else {
        @rabbita.Val::constant(@html.nothing)
      }
    },
    by=enabled => enabled.to_string(),
  )
}

///|
fn visible_tips(
  id : String,
  messages : @rabbita.Val[Array[@html.Html]],
  previous_label : @rabbita.Val[String],
  copy_labels : @rabbita.Val[(String, String, String)],
  interval : Int32,
) -> @rabbita.Val[@html.Html] {
  let (state, emit) = @rabbita.create_state_with_input(
    input=messages,
    init=(_, messages) => {
      ((@random.int32(limit=messages.length().max(1)), false), @rabbita.none)
    },
    update=(state, messages, msg, _) => {
      let count = messages.length().max(1)
      let next = match msg {
        Pause(paused) => (state.0, paused)
        Previous => ((state.0 + count - 1) % count, state.1)
        Advance if !state.1 => ((state.0 + 1) % count, false)
        _ => state
      }
      (next, @rabbita.none)
    },
    subscriptions=(state, messages, emit) => {
      if messages.length() > 1 && !state.1 {
        @sub.every(interval.max(1000), emit(Advance))
      } else {
        @sub.none
      }
    },
  )
  state.view4(messages, previous_label, copy_labels, (
    state,
    messages,
    previous_label,
    copy_labels,
  ) => {
    if messages.is_empty() {
      return @html.nothing
    }
    let index = state.0 % messages.length()
    @html.div(
      class="ui-tips",
      attrs=@html.Attrs::build()
        .id(id)
        .data_set("tips", "")
        .data_set("ui-selectable", "")
        .data_set("tip-index", index.to_string())
        .data_set("tip-paused", state.1.to_string())
        .on_mouseenter(_ => emit(Pause(true)))
        .on_mouseleave(_ => emit(Pause(false))),
      [
        @copy.view(
          copy_labels.0,
          @copy.text(
            () => {
              let text = tip_text(id)
              if text.is_empty() {
                None
              } else {
                Some(text)
              }
            },
            copy_labels.1,
            copy_labels.2,
          ),
          class="ui-tip-copy",
          attrs=@html.Attrs::build().data_set("tip-copy", ""),
          icon_size=16,
        ),
        if messages.length() > 1 {
          @html.button(
            class="ui-tip-previous",
            on_click=emit(Previous),
            attrs=@html.Attrs::build()
              .aria_label(previous_label)
              .data_set("tip-previous", "")
              .data_set("tooltip", previous_label),
            @svg.svg(
              width=12,
              height=12,
              view_box="0 0 24 24",
              attrs=@svg.Attrs::build()
                .fill("none")
                .stroke("currentColor")
                .stroke_width("2"),
              [@svg.path(d="m15 5-7 7 7 7")],
            ),
          )
        } else {
          @html.nothing
        },
        @html.div(
          class="ui-tip-messages",
          messages.mapi((at, text) => {
            @html.span(
              class="ui-tip-text",
              attrs=@html.Attrs::build()
                .data_set("tip-active", (at == index).to_string())
                .aria_hidden((at != index).to_string()),
              [
                @html.span(
                  class="ui-tip-symbol",
                  attrs=@html.Attrs::build().aria_hidden("true"),
                  @html.text("💡"),
                ),
                text,
              ],
            )
          }),
        ),
      ],
    )
  })
}

///|
/// Copy rendered keycaps and the inline light-bulb exactly as displayed.
extern "js" fn tip_text(id : String) -> String =
  #|id => document.getElementById(id)?.querySelector('[data-tip-active="true"]')?.innerText ?? ''
