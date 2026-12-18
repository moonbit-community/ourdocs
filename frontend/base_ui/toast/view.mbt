///|
/// Stable IDs update an existing notice instead of stacking repeated feedback.
pub fn show(
  id : String,
  message : String,
  tone~ : Tone = Info,
  duration~ : Int32 = 4000,
  scope~ : String = "",
  action~ : String = "",
) -> @rabbita.Cmd {
  let raw = (
    {
      "kind": "show",
      "id": id,
      "message": message,
      "tone": @json.ToJson::to_json(tone),
      "duration": duration,
      "action": action,
    } : Json).stringify()
  @cmd.custom_cmd(_ => publish(scope, raw))
}

///|
pub fn dismiss(id : String, scope~ : String = "") -> @rabbita.Cmd {
  @cmd.custom_cmd(_ => {
    publish(
      scope,
      (
        {
          "kind": "dismiss",
          "id": id,
          "message": "",
          "tone": @json.ToJson::to_json(Info),
          "duration": 0,
        } : Json).stringify(),
    )
  })
}

///|
priv suberror Binding {
  Binding(String, String, @rabbita.Emit[Msg])
}

///|
pub fn view(
  labels : @rabbita.Val[(String, String)],
  scope~ : String = "",
) -> @rabbita.Val[@html.Html] {
  let region = if scope.is_empty() {
    "ourdocs-toasts"
  } else {
    scope + "-toasts"
  }
  let announcer = if scope.is_empty() {
    "ourdocs-toast-announcer"
  } else {
    scope + "-toast-announcer"
  }
  let (state, emit) = @rabbita.create_state_with_init(
    init=_ => ({ items: [], suspended: false, revision: 0, }, @rabbita.none),
    update=(state : State, msg, emit) => {
      let next = update(state, msg)
      let announcement = match msg {
        Show(_, message, _, _, _) if !next.suspended => message
        Suspend(false) if state.suspended =>
          next.items.last().map(item => item.message).unwrap_or("")
        _ => ""
      }
      let commands = [
        @cmd.custom_cmd(
          _ => {
            sync(
              region,
              announcer,
              !next.items.is_empty() && !next.suspended,
              announcement,
            )
          },
          kind=@cmd.after_render,
        ),
      ]
      for item in next.items {
        if item.closing &&
          !state.items.any(previous => {
            previous.id == item.id &&
            previous.closing &&
            previous.revision == item.revision
          }) {
          commands.push(@cmd.delay(emit(Removed(item.id, item.revision)), 180))
        }
      }
      (next, @cmd.batch(commands))
    },
    subscriptions=(state, emit) => {
      @sub.batch([
        @sub.custom_sub(
          region,
          Local,
          Binding(scope, region, emit),
          @sub.SubLoader(load),
        ),
        if !state.items.is_empty() && !state.suspended {
          @sub.every(250, emit(Tick))
        } else {
          @sub.none
        },
      ])
    },
  )
  state.view2(labels, (state, labels) => {
    @html.fragment([
      @html.div(
        class="ui-toast-region",
        attrs=@html.Attrs::build()
          .id(region)
          .attribute("popover", "manual")
          .role("region")
          .aria_label(labels.0),
        @html.div(
          class="ui-toast-stack",
          state.items.fold(init=Map([]), (items : Map[String, @html.Html], item) => {
            items[item.id] = @html.div(
              class="ui-toast",
              attrs=(if item.closing {
                  @html.Attrs::build()
                  .data_set("closing", "")
                  .attribute("inert", "")
                  .aria_hidden("true")
                } else {
                  @html.Attrs::build()
                })
                .data_set("toast-id", item.id)
                .data_set(
                  "toast-tone",
                  match item.tone {
                    Info => "info"
                    Success => "success"
                    Error => "error"
                  },
                ),
              [
                @html.span(class="ui-toast-icon", icon(Some(item.tone))),
                @html.span(class="ui-toast-message", item.message),
                if item.action.is_empty() {
                  @html.nothing
                } else {
                  @html.button(
                    type_="button",
                    class="ui-toast-action",
                    attrs=@html.Attrs::build().data_set("toast-action", item.id),
                    item.action,
                  )
                },
                @html.button(
                  type_="button",
                  class="ui-toast-close",
                  attrs=@html.Attrs::build()
                    .aria_label(labels.1)
                    .data_set("toast-dismiss", item.id),
                  on_click=emit(Dismiss(item.id)),
                  icon(None),
                ),
              ],
            )
            items
          }),
        ),
      ),
      @html.div(
        class="ui-toast-announcer",
        attrs=@html.Attrs::build()
          .id(announcer)
          .aria_live("polite")
          .aria_atomic("true"),
        @html.nothing,
      ),
    ])
  })
}

///|
fn icon(tone : Tone?) -> @html.Html {
  @svg.svg(
    view_box="0 0 24 24",
    width=18,
    height=18,
    attrs=@svg.Attrs::build()
      .fill("none")
      .stroke("currentColor")
      .stroke_width("1.7")
      .stroke_linecap("round")
      .stroke_linejoin("round"),
    [
      @svg.path(
        d=match tone {
          Some(Success) => "m5 12 4 4L19 6"
          Some(Error) => "M12 3 2 21h20L12 3 M12 9v5 M12 17h.01"
          Some(Info) => "M12 8h.01 M12 11v6 M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18"
          None => "m6 6 12 12 M18 6 6 18"
        },
      ),
    ],
  )
}

///|
fn load(payload : Error, scheduler : &@cmd.Scheduler) -> @sub.RunningSub? {
  guard payload is Binding(scope, region, emit) else { return None }
  let mut tagger = emit
  let stop = attach(scope, region, raw => {
    let wire : Wire = @json.from_json(@json.parse(raw)) catch { _ => return }
    let msg = match wire.kind {
      "show" =>
        Show(
          wire.id,
          wire.message,
          wire.tone,
          wire.duration,
          wire.action.unwrap_or(""),
        )
      "dismiss" => Dismiss(wire.id)
      "hover" => Hover(wire.id, wire.duration == 1)
      "focus" => Focus(wire.id, wire.duration == 1)
      "suspend" => Suspend(wire.duration == 1)
      _ => return
    }
    scheduler.add(tagger(msg))
  })
  Some({
    unload: _ => stop(),
    update_tagger: payload => {
      if payload is Binding(_, _, next) {
        tagger = next
      }
    },
  })
}

///|
#derive(FromJson)
priv struct Wire {
  kind : String
  id : String
  message : String
  tone : Tone
  duration : Int32
  action : String?
}
