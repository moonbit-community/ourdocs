///|
/// Local committed input is distinct from selection changes and remote updates.
pub fn input_events(id : String, emit : @rabbita.Emit[InputEvent]) -> @sub.Sub {
  @sub.custom_sub(
    "input-events:" + id,
    Local,
    InputEvents(id, emit),
    @sub.SubLoader(load_input_events),
  )
}

///|
priv suberror InputEvents {
  InputEvents(String, @rabbita.Emit[InputEvent])
}

///|
fn load_input_events(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is InputEvents(id, emit) else { return None }
  let mut tagger = emit
  let bridge = listen_input_events(id, raw => {
    let event : InputEvent = @json.from_json(@json.parse(raw)) catch {
      _ => return
    }
    scheduler.add(tagger(event))
  })
  Some({
    unload: _ => stop_input_events(bridge),
    update_tagger: payload => {
      if payload is InputEvents(_, emit) {
        tagger = emit
      }
    },
  })
}

///|
#external
priv type InputEventsBridge

///|
extern "js" fn listen_input_events(
  id : String,
  callback : (String) -> Unit,
) -> InputEventsBridge =
  #|(id,callback)=>{const abort=new AbortController();document.addEventListener('ourdocs-editor-input',event=>{if(event.detail.id===id)callback(event.detail.raw);},{signal:abort.signal});return abort;}

///|
extern "js" fn stop_input_events(bridge : InputEventsBridge) -> Unit =
  #|bridge=>bridge.abort()

///|
extern "js" fn notify_view_update(id : String) -> Unit =
  #|id=>document.dispatchEvent(new CustomEvent('ourdocs-editor-view',{detail:id}))

///|
extern "js" fn notify_input_event(id : String, raw : String) -> Unit =
  #|(id,raw)=>document.dispatchEvent(new CustomEvent('ourdocs-editor-input',{detail:{id,raw}}))
