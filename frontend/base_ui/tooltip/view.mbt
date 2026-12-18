///|
priv suberror Binding {
  Binding(@rabbita.Emit[Msg])
}

///|
/// Mount once with the application shell; tooltip text stays in host attributes.
pub fn view() -> @rabbita.Val[@html.Html] {
  let (state, _) = @rabbita.create_state_with_init(
    init=_ => (State::new(), @rabbita.none),
    update=(state, msg, emit) => {
      let (next, wait) = update(state, msg)
      let delay = match wait {
        Some(OpenAfter(target, revision, delay)) =>
          @cmd.delay(emit(Open(target, revision)), delay)
        Some(CloseAfter(revision)) => @cmd.delay(emit(Close(revision)), 140)
        None => @rabbita.none
      }
      (next, @cmd.batch([@cmd.custom_cmd(_ => sync(next.shown)), delay]))
    },
    subscriptions=(_, emit) => {
      @sub.custom_sub(
        "global-tooltips",
        Local,
        Binding(emit),
        @sub.SubLoader(load),
      )
    },
  )
  state.view(_ => @html.nothing)
}

///|
fn load(payload : Error, scheduler : &@cmd.Scheduler) -> @sub.RunningSub? {
  guard payload is Binding(emit) else { return None }
  let mut tagger = emit
  let stop = attach(raw => {
    let wire : Wire = @json.from_json(@json.parse(raw)) catch { _ => return }
    let msg = match wire.kind {
      "hover" => Hover(wire.target)
      "leave" => Leave(wire.target)
      "focus" => Focus(wire.target)
      "blur" => Blur(wire.target)
      "gone" => Gone(wire.target)
      "dismiss" => Dismiss
      _ => return
    }
    scheduler.add(tagger(msg))
  })
  Some({
    unload: _ => stop(),
    update_tagger: payload => if payload is Binding(next) { tagger = next },
  })
}

///|
#derive(FromJson)
priv struct Wire {
  kind : String
  target : String
}
