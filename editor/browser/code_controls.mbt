///|
#derive(Eq)
pub(all) struct CodeCopyLabels {
  copied : String
  failed : String
}

///|
pub extend CodeCopyLabels with Eq::{equal, not_equal}

///|
#derive(Eq)
priv enum CopyStatus {
  Pending
  Copied
  Failed
}

///|
#derive(Eq)
priv struct CopyState {
  status : CopyStatus
  request : Int32
}

///|
#derive(Eq)
priv struct CodeControls {
  wrapped : Set[String]
  states : Map[String, CopyState]
  next : Int32
}

///|
priv enum CodeControlMsg {
  ToggleWordWrap(String)
  CopyCode(String)
  CopiedCode(String, Int32, Bool)
  ClearCopy(String, Int32)
}

///|
fn code_controls(
  editor_id : String,
  session : @collab.Session,
) -> (@rabbita.Val[CodeControls], @rabbita.Emit[CodeControlMsg]) {
  @rabbita.create_state_with_init(
    init=_ => ({ states: Map([]), wrapped: Set([]), next: 0, }, @rabbita.none),
    update=(state, msg, emit) => {
      let states = state.states.filter((id, _) => {
        session.view().snapshot.document
        .leaves()
        .any(leaf => leaf.id == id && leaf.kind is CodeBlock(_))
      })
      let wrapped = Set::from_array(
        state.wrapped
        .iter()
        .filter(id => {
          session.view().snapshot.document
          .leaves()
          .any(leaf => leaf.id == id && leaf.kind is CodeBlock(_))
        })
        .to_array(),
      )
      match msg {
        ToggleWordWrap(id) => {
          if session.view().composing ||
            !session.view().snapshot.document
            .leaves()
            .any(leaf => leaf.id == id && leaf.kind is CodeBlock(_)) {
            return (state, @rabbita.none)
          }
          if wrapped.contains(id) {
            wrapped.remove(id) |> ignore
          } else {
            wrapped.add(id)
          }
          (
            { ..state, states, wrapped, },
            @cmd.custom_cmd(
              _ => refresh_code_layout(editor_id),
              kind=@cmd.after_render,
            ),
          )
        }
        CopyCode(id) => {
          if states
            .get(id)
            .map(value => value.status == Pending)
            .unwrap_or(false) {
            return (state, @rabbita.none)
          }
          guard session.view().snapshot.document
            .leaves()
            .iter()
            .find_first(leaf => leaf.id == id && leaf.kind is CodeBlock(_))
            is Some(leaf) else {
            return ({ ..state, states, wrapped, }, @rabbita.none)
          }
          let request = state.next + 1
          states[id] = { status: Pending, request, }
          (
            { states, wrapped, next: request, },
            @cmd.custom_cmd(scheduler => {
              copy_source(leaf.text, ok => {
                scheduler.add(emit(CopiedCode(id, request, ok)))
              })
            }),
          )
        }
        CopiedCode(id, request, ok) => {
          guard states.get(id) is Some(value) && value.request == request else {
            return ({ ..state, states, wrapped, }, @rabbita.none)
          }
          states[id] = { status: if ok { Copied } else { Failed }, request, }
          (
            { ..state, states, wrapped, },
            @cmd.delay(emit(ClearCopy(id, request)), 2400),
          )
        }
        ClearCopy(id, request) => {
          if states
            .get(id)
            .map(value => value.request == request)
            .unwrap_or(false) {
            states.remove(id) |> ignore
          }
          ({ ..state, states, wrapped, }, @rabbita.none)
        }
      }
    },
  )
}

///|
fn code_copy_icon(status : CopyStatus?) -> @html.Html {
  let path = match status {
    Some(Copied) => "m5 12 4 4L19 6"
    Some(Failed) => "M12 4v9 M12 19h.01"
    _ => "M9 9h11v11H9z M5 15H3V3h12v2"
  }
  @html.span(
    attrs=@html.Attrs::build().aria_hidden("true"),
    @svg.svg(
      view_box="0 0 24 24",
      width=18,
      height=18,
      attrs=@svg.Attrs::build()
        .fill("none")
        .stroke("currentColor")
        .stroke_width("1.6")
        .stroke_linecap("round")
        .stroke_linejoin("round"),
      [@svg.path(d=path)],
    ),
  )
}

///|
/// Browser interop copies exact source. The compatibility path owns no editor
/// selection and restores focus without scrolling after its temporary textarea.
extern "js" fn copy_source(source : String, done : (Bool) -> Unit) -> Unit =
  #|(source,done)=>{
  #| const fallback=()=>{
  #|   const active=document.activeElement,selection=document.getSelection(),ranges=[];if(selection)for(let i=0;i<selection.rangeCount;i++)ranges.push(selection.getRangeAt(i).cloneRange());
  #|   const input=document.createElement('textarea');input.value=source;input.readOnly=true;input.setAttribute('aria-hidden','true');input.tabIndex=-1;input.style.cssText='position:fixed;left:-10000px;top:0;width:1px;height:1px;opacity:0;';document.body.append(input);
  #|   let ok=false;try{input.focus({preventScroll:true});input.select();ok=document.execCommand('copy');}catch{}finally{input.remove();if(active?.isConnected)active.focus({preventScroll:true});if(selection){selection.removeAllRanges();for(const range of ranges)if(range.startContainer.isConnected&&range.endContainer.isConnected)selection.addRange(range);}}return ok;
  #| };
  #| try{if(navigator.clipboard?.writeText){navigator.clipboard.writeText(source).then(()=>done(true),()=>done(fallback()));}else done(fallback());}catch{done(fallback());}
  #|}

///|
fn word_wrap_icon() -> @html.Html {
  @html.span(
    attrs=@html.Attrs::build().aria_hidden("true"),
    @svg.svg(
      view_box="0 0 24 24",
      width=18,
      height=18,
      attrs=@svg.Attrs::build()
        .fill("none")
        .stroke("currentColor")
        .stroke_width("1.6")
        .stroke_linecap("round")
        .stroke_linejoin("round"),
      [@svg.path(d="M3 6h18 M3 11h14a4 4 0 0 1 0 8h-5 M15 16l-3 3 3 3 M3 16h5")],
    ),
  )
}

///|
extern "js" fn refresh_code_layout(id : String) -> Unit =
  #|id=>{const manager=document[Symbol.for('ourdocs.blocks.input.v1')],entry=manager?.entries.get(id);if(entry){entry.syntax.schedule();manager.sync(id,JSON.stringify(entry.state));}}
