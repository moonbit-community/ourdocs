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
priv struct CodeCopies {
  states : Map[String, CopyState]
  next : Int32
}

///|
priv enum CodeControlMsg {
  CopyCode(String)
  CopiedCode(String, Int32, Bool)
  ClearCopy(String, Int32)
}

///|
fn code_copies(
  session : @collab.Session,
) -> (@rabbita.Val[CodeCopies], @rabbita.Emit[CodeControlMsg]) {
  @rabbita.create_state_with_init(
    init=_ => ({ states: Map([]), next: 0, }, @rabbita.none),
    update=(state, msg, emit) => {
      let states = state.states.filter((id, _) => {
        session.view().snapshot.document
        .leaves()
        .any(leaf => leaf.id == id && leaf.kind is CodeBlock(_))
      })
      match msg {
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
            return ({ ..state, states, }, @rabbita.none)
          }
          let request = state.next + 1
          states[id] = { status: Pending, request, }
          (
            { states, next: request, },
            @cmd.custom_cmd(scheduler => {
              copy_source(leaf.text, ok => {
                scheduler.add(emit(CopiedCode(id, request, ok)))
              })
            }),
          )
        }
        CopiedCode(id, request, ok) => {
          guard states.get(id) is Some(value) && value.request == request else {
            return ({ ..state, states, }, @rabbita.none)
          }
          states[id] = { status: if ok { Copied } else { Failed }, request, }
          ({ ..state, states, }, @cmd.delay(emit(ClearCopy(id, request)), 2400))
        }
        ClearCopy(id, request) => {
          if states
            .get(id)
            .map(value => value.request == request)
            .unwrap_or(false) {
            states.remove(id) |> ignore
          }
          ({ ..state, states, }, @rabbita.none)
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
