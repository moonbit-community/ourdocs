///|
priv enum Msg {
  Advance
  Previous
  Pause(Bool)
  Copy
  Copied(Bool)
  ClearCopy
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
  let input = messages.map(messages => (messages, true))
  let (state, emit) = @rabbita.create_state_with_input(
    input~,
    init=(_, input) => {
      ((@random.int32(limit=input.0.length().max(1)), false, 0), @rabbita.none)
    },
    update=(state, input, msg, emit) => {
      if msg is Copy {
        return (
          state,
          @cmd.custom_cmd(scheduler => {
            copy_tip(id, ok => scheduler.add(emit(Copied(ok))))
          }),
        )
      }
      if msg is Copied(ok) {
        return (
          (state.0, state.1, if ok { 1 } else { 2 }),
          @cmd.delay(emit(ClearCopy), 2400),
        )
      }
      let count = input.0.length()
      let next = match msg {
        Pause(paused) => (state.0, paused, state.2)
        Previous => ((state.0 + count.max(1) - 1) % count.max(1), state.1, 0)
        Advance =>
          if input.1 && !state.1 {
            ((state.0 + 1) % count.max(1), false, 0)
          } else {
            state
          }
        ClearCopy => (state.0, state.1, 0)
        _ => state
      }
      (next, @rabbita.none)
    },
    subscriptions=(state, input, emit) => {
      if !input.1 {
        return @sub.none
      }
      if input.0.length() > 1 && !state.1 {
        @sub.every(interval.max(1000), emit(Advance))
      } else {
        @sub.none
      }
    },
  )
  state.view4(input, previous_label, copy_labels, (
    state,
    input,
    previous_label,
    copy_labels,
  ) => {
    if !input.1 || input.0.is_empty() {
      return @html.nothing
    }
    let index = state.0 % input.0.length()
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
        @html.button(
          class="ui-tip-copy",
          on_click=emit(Copy),
          attrs=@html.Attrs::build()
            .aria_label(copy_labels.0)
            .data_set("tip-copy", "")
            .data_set("copy-status", state.2.to_string())
            .data_set(
              "tooltip",
              if state.2 == 1 {
                copy_labels.1
              } else if state.2 == 2 {
                copy_labels.2
              } else {
                copy_labels.0
              },
            ),
          @svg.svg(
            width=16,
            height=16,
            view_box="0 0 24 24",
            attrs=@svg.Attrs::build()
              .fill("none")
              .stroke("currentColor")
              .stroke_width("1.6"),
            [
              @svg.path(
                d=if state.2 == 1 {
                  "m5 12 4 4L19 6"
                } else if state.2 == 2 {
                  "M12 4v9 M12 19h.01"
                } else {
                  "M9 9h11v11H9z M5 15H3V3h12v2"
                },
              ),
            ],
          ),
        ),
        if input.0.length() > 1 {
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
          input.0.mapi((at, text) => {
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
extern "js" fn copy_tip(id : String, done : (Bool) -> Unit) -> Unit =
  #|(id,done)=>{const tip=document.getElementById(id)?.querySelector('[data-tip-active=true]');if(!tip){done(false);return;}const text=tip.innerText;try{if(navigator.clipboard?.writeText)navigator.clipboard.writeText(text).then(()=>done(true),()=>done(false));else done(false);}catch{done(false);}}
