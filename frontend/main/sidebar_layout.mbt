///|
#derive(Eq, @json.FromJson, @json.ToJson)
struct SidebarLayout {
  width : Int32
  collapsed : Bool
}

///|
let sidebar_default_width : Int32 = 260

///|
enum SidebarMsg {
  ToggleSidebar
  ResizeSidebar(Int32)
  ResetSidebar
}

///|
fn SidebarLayout::normalized(self : SidebarLayout) -> SidebarLayout {
  { ..self, width: self.width.max(200).min(400), }
}

///|
fn update_sidebar_layout(
  state : SidebarLayout,
  msg : SidebarMsg,
) -> SidebarLayout {
  match msg {
    ToggleSidebar => { ..state, collapsed: !state.collapsed, }
    ResizeSidebar(width) => { ..state, width, }.normalized()
    ResetSidebar => { ..state, width: sidebar_default_width, }
  }
}

///|
suberror SidebarBinding {
  SidebarBinding(String, @rabbita.Emit[SidebarMsg])
}

///|
fn sidebar_layout_component(
  owner : String,
) -> (@rabbita.Val[SidebarLayout], @rabbita.Emit[SidebarMsg]) {
  @rabbita.create_state_with_init(
    init=_ => {
      let state : SidebarLayout = @json.from_json(
        @json.parse(load_sidebar_layout(owner)),
      ) catch {
        _ => { width: sidebar_default_width, collapsed: false, }
      }
      (state.normalized(), @rabbita.none)
    },
    update=(state, msg, _) => {
      let next = update_sidebar_layout(state, msg)
      (
        next,
        @cmd.custom_cmd(
          _ => {
            store_sidebar_layout(owner, @json.ToJson::to_json(next).stringify())
            if next.collapsed {
              retire_sidebar_controls()
            } else if msg is ToggleSidebar {
              focus_sidebar_collapse()
            }
          },
          kind=@cmd.after_render,
        ),
      )
    },
    subscriptions=(_, emit) => {
      @sub.custom_sub(
        "sidebar-layout:" + owner,
        Local,
        SidebarBinding(owner, emit),
        @sub.SubLoader(load_sidebar_binding),
      )
    },
  )
}

///|
fn load_sidebar_binding(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is SidebarBinding(owner, emit) else { return None }
  let mut tagger = emit
  let stop = listen_sidebar_resize(
    owner,
    width => scheduler.add(tagger(ResizeSidebar(width))),
    () => scheduler.add(tagger(ResetSidebar)),
  )
  Some({
    unload: _ => stop(),
    update_tagger: payload => {
      if payload is SidebarBinding(_, next) {
        tagger = next
      }
    },
  })
}

///|
extern "js" fn load_sidebar_layout(owner : String) -> String =
  #|owner=>{try{return localStorage.getItem('ourdocs.sidebar.v1:'+owner)||'';}catch{return '';}}

///|
extern "js" fn store_sidebar_layout(owner : String, value : String) -> Unit =
  #|(owner,value)=>{try{localStorage.setItem('ourdocs.sidebar.v1:'+owner,value);}catch{}}

///|
extern "js" fn retire_sidebar_controls() -> Unit =
  #|()=>{
  #| const sidebar=document.getElementById('workspace-sidebar');
  #| for(const popover of sidebar?.querySelectorAll('[popover]')||[])if(popover.matches(':popover-open'))popover.hidePopover();
  #| document.querySelector('[data-sidebar-toggle="expand"]')?.focus({preventScroll:true});
  #|}

///|
extern "js" fn focus_sidebar_collapse() -> Unit =
  #|()=>document.querySelector('[data-sidebar-toggle="collapse"]')?.focus({preventScroll:true})

///|
extern "js" fn listen_sidebar_resize(
  owner : String,
  resized : (Int32) -> Unit,
  reset : () -> Unit,
) -> () -> Unit =
  #|(owner,resized,reset)=>{
  #| const abort=new AbortController(),options={signal:abort.signal};let drag=null;
  #| const handle=target=>{const el=target.closest?.('[data-sidebar-resize]');return el?.closest('[data-sidebar-owner]')?.dataset.sidebarOwner===owner?el:null;};
  #| const maxWidth=root=>Math.max(200,Math.min(400,root.clientWidth-parseFloat(getComputedStyle(root).getPropertyValue('--sidebar-main-min'))));
  #| const clamp=(root,width)=>Math.max(200,Math.min(maxWidth(root),Math.round(width)));
  #| const resizeRoot=el=>el.closest('[data-sidebar-owner]');
  #| const sync=el=>{if(!el?.getClientRects().length)return;const root=resizeRoot(el);el.setAttribute('aria-valuemax',String(maxWidth(root)));el.setAttribute('aria-valuenow',String(Math.round(root.querySelector('.sidebar').getBoundingClientRect().width)));};
  #| const finish=(cancel=false)=>{
  #|   if(!drag)return;const value=drag;drag=null;document.documentElement.classList.remove('sidebar-is-resizing');
  #|   if(value.handle.hasPointerCapture?.(value.pointer))value.handle.releasePointerCapture(value.pointer);
  #|   if(cancel){value.root.style.setProperty('--sidebar-width',value.preferred);sync(value.handle);}
  #|   else if(value.width!==value.original)resized(value.width);
  #|   else {value.root.style.setProperty('--sidebar-width',value.preferred);sync(value.handle);}
  #| };
  #| document.addEventListener('pointerdown',event=>{
  #|   const el=handle(event.target);if(!el?.getClientRects().length||event.button!==0)return;
  #|   event.preventDefault();el.focus({preventScroll:true});const root=resizeRoot(el),sidebar=root.querySelector('.sidebar'),width=Math.round(sidebar.getBoundingClientRect().width);
  #|   drag={root,handle:el,pointer:event.pointerId,start:event.clientX,preferred:root.style.getPropertyValue('--sidebar-width'),original:width,width};el.setPointerCapture(event.pointerId);document.documentElement.classList.add('sidebar-is-resizing');
  #| },options);
  #| document.addEventListener('pointermove',event=>{
  #|   if(!drag||drag.pointer!==event.pointerId)return;event.preventDefault();drag.width=clamp(drag.root,drag.original+event.clientX-drag.start);
  #|   drag.root.style.setProperty('--sidebar-width',drag.width+'px');drag.handle.setAttribute('aria-valuenow',String(drag.width));
  #| },options);
  #| document.addEventListener('pointerup',event=>{if(drag?.pointer===event.pointerId)finish();},options);
  #| document.addEventListener('pointercancel',()=>finish(true),options);
  #| document.addEventListener('lostpointercapture',()=>finish(true),options);
  #| window.addEventListener('blur',()=>finish(true),options);
  #| window.addEventListener('resize',()=>{finish(true);sync([...document.querySelectorAll('[data-sidebar-resize]')].find(handle));},options);
  #| document.addEventListener('focusin',event=>sync(handle(event.target)),options);
  #| document.addEventListener('keydown',event=>{
  #|   if(drag&&event.key==='Escape'){event.preventDefault();event.stopImmediatePropagation();finish(true);return;}
  #|   const el=handle(event.target);if(!el?.getClientRects().length)return;
  #|   const root=resizeRoot(el),step=event.shiftKey?32:8,current=Math.round(root.querySelector('.sidebar').getBoundingClientRect().width);
  #|   if(['ArrowLeft','ArrowRight','Home','End'].includes(event.key)){event.preventDefault();const width=clamp(root,event.key==='Home'?200:event.key==='End'?400:current+(event.key==='ArrowLeft'?-step:step));if(width!==current)resized(width);}
  #|   else if(event.key==='Enter'){event.preventDefault();reset();requestAnimationFrame(()=>sync(el));}
  #| },options);
  #| document.addEventListener('dblclick',event=>{if(handle(event.target)){event.preventDefault();reset();}},options);
  #| return()=>{finish(true);abort.abort();};
  #|}
