///|
#derive(Eq, @json.FromJson, @json.ToJson)
struct SidebarPreference {
  width : Int32?
  collapsed : Bool
}

///|
#derive(Eq)
struct SidebarLayout {
  width : Int32?
  collapsed : Bool
  compact : Bool
}

///|
let sidebar_min_width : Int32 = 200

///|
let sidebar_max_width : Int32 = 480

///|
enum SidebarMsg {
  ToggleSidebar
  ResizeSidebar(Int32)
  ResetSidebar
  SidebarCompact(Bool)
}

///|
fn SidebarLayout::normalized(self : SidebarLayout) -> SidebarLayout {
  {
    ..self,
    width: self.width.map(width => {
      width.max(sidebar_min_width).min(sidebar_max_width)
    }),
  }
}

///|
fn update_sidebar_layout(
  state : SidebarLayout,
  msg : SidebarMsg,
) -> SidebarLayout {
  match msg {
    ToggleSidebar => { ..state, collapsed: !state.collapsed, }
    ResizeSidebar(width) => { ..state, width: Some(width), }.normalized()
    ResetSidebar => { ..state, width: None, }
    SidebarCompact(compact) => { ..state, compact, }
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
      let preference : SidebarPreference = @json.from_json(
        @json.parse(load_sidebar_layout(owner)),
      ) catch {
        _ => { width: None, collapsed: false, }
      }
      let state : SidebarLayout = {
        width: preference.width,
        collapsed: preference.collapsed,
        compact: sidebar_compact(),
      }
      (state.normalized(), @rabbita.none)
    },
    update=(state, msg, _) => {
      let next = update_sidebar_layout(state, msg)
      if msg is SidebarCompact(_) {
        return (next, @rabbita.none)
      }
      (
        next,
        @cmd.custom_cmd(
          _ => {
            let preference : SidebarPreference = {
              width: next.width,
              collapsed: next.collapsed,
            }
            store_sidebar_layout(
              owner,
              @json.ToJson::to_json(preference).stringify(),
            )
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
    compact => scheduler.add(tagger(SidebarCompact(compact))),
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
extern "js" fn sidebar_compact() -> Bool =
  #|()=>matchMedia('(max-width: 820px)').matches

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
  compact : (Bool) -> Unit,
) -> () -> Unit =
  #|(owner,resized,reset,compact)=>{
  #| const abort=new AbortController(),options={signal:abort.signal};let drag=null,mountedHandle,nav;
  #| const compactLayout=matchMedia('(max-width: 820px)');
  #| compactLayout.addEventListener('change',event=>{
  #|   const navigation=document.getElementById('workspace-sidebar-navigation');
  #|   if(navigation?.open)navigation.close();
  #|   compact(event.matches);
  #| },options);
  #| document.addEventListener('click',event=>{
  #|   if(event.defaultPrevented||event.button!==0||event.metaKey||event.ctrlKey||event.shiftKey||event.altKey)return;
  #|   const navigation=event.target.closest?.('a[href]')?.closest('#workspace-sidebar-navigation[open]');
  #|   if(navigation)requestAnimationFrame(()=>{
  #|     if(navigation.open)navigation.close();
  #|   });
  #| },{...options,capture:true});
  #| const handle=target=>{const el=target.closest?.('[data-sidebar-resize]');return el?.closest('[data-sidebar-owner]')?.dataset.sidebarOwner===owner?el:null;};
  #| const limits=root=>{
  #|   const style=getComputedStyle(root),available=root.clientWidth;
  #|   const min=parseFloat(style.getPropertyValue('--sidebar-min-width'));
  #|   const main=parseFloat(style.getPropertyValue('--sidebar-main-min'));
  #|   const maxWidth=parseFloat(style.getPropertyValue('--sidebar-max-width'));
  #|   return {min,max:Math.max(min,Math.min(maxWidth,available-main))};
  #| };
  #| const clamp=(width,min,max)=>Math.max(min,Math.min(max,width));
  #| const resizeRoot=el=>el.closest('[data-sidebar-owner]');
  #| const currentWidth=root=>Math.round(root.querySelector('.sidebar').getBoundingClientRect().width);
  #| const sync=el=>{
  #|   if(!el?.getClientRects().length)return;
  #|   const root=resizeRoot(el),{min,max}=limits(root);
  #|   el.setAttribute('aria-valuemax',String(max));
  #|   el.setAttribute('aria-valuenow',String(clamp(currentWidth(root),min,max)));
  #| };
  #| const alignNavigation=()=>{
  #|   if(!nav?.offsetWidth)return;
  #|   // Fit native scrollbar gutters inside the shared sidebar inset.
  #|   const gutter=(nav.offsetWidth-nav.clientWidth)/2+'px',style=nav.closest('.sidebar').style;
  #|   if(style.getPropertyValue('--sidebar-nav-gutter')!==gutter)style.setProperty('--sidebar-nav-gutter',gutter);
  #| };
  #| const navSize=new ResizeObserver(alignNavigation);
  #| const syncCurrent=()=>{
  #|   mountedHandle=[...document.querySelectorAll('[data-sidebar-resize]')].find(handle);
  #|   const nextNav=mountedHandle?.closest('.sidebar')?.querySelector('.sidebar-tree');
  #|   if(nextNav!==nav){
  #|     navSize.disconnect();nav=nextNav;
  #|     if(nav){navSize.observe(nav);alignNavigation();}
  #|   }
  #|   sync(mountedHandle);
  #| };
  #| const mounts=new MutationObserver(()=>{if(!mountedHandle?.isConnected)syncCurrent();});
  #| mounts.observe(document.getElementById('app'),{childList:true,subtree:true});
  #| syncCurrent();
  #| const finish=(cancel=false)=>{
  #|   if(!drag)return;const value=drag;drag=null;document.documentElement.classList.remove('sidebar-is-resizing');
  #|   if(value.handle.hasPointerCapture?.(value.pointer))value.handle.releasePointerCapture(value.pointer);
  #|   if(cancel){value.root.style.setProperty('--sidebar-width',value.preferred);sync(value.handle);}
  #|   else if(value.width!==value.original)resized(value.width);
  #|   else {value.root.style.setProperty('--sidebar-width',value.preferred);sync(value.handle);}
  #| };
  #| document.addEventListener('pointerdown',event=>{
  #|   const el=handle(event.target);if(!el?.getClientRects().length||event.button!==0)return;
  #|   event.preventDefault();el.focus({preventScroll:true});const root=resizeRoot(el),width=currentWidth(root);
  #|   drag={root,handle:el,pointer:event.pointerId,start:event.clientX,preferred:root.style.getPropertyValue('--sidebar-width'),original:width,width};el.setPointerCapture(event.pointerId);document.documentElement.classList.add('sidebar-is-resizing');
  #| },options);
  #| document.addEventListener('pointermove',event=>{
  #|   if(!drag||drag.pointer!==event.pointerId)return;event.preventDefault();
  #|   const {min,max}=limits(drag.root);drag.width=clamp(Math.round(drag.original+event.clientX-drag.start),min,max);
  #|   drag.root.style.setProperty('--sidebar-width',drag.width+'px');drag.handle.setAttribute('aria-valuenow',String(drag.width));
  #| },options);
  #| document.addEventListener('pointerup',event=>{if(drag?.pointer===event.pointerId)finish();},options);
  #| document.addEventListener('pointercancel',()=>finish(true),options);
  #| document.addEventListener('lostpointercapture',()=>finish(true),options);
  #| window.addEventListener('blur',()=>finish(true),options);
  #| window.addEventListener('resize',()=>{finish(true);syncCurrent();},options);
  #| document.addEventListener('focusin',event=>sync(handle(event.target)),options);
  #| document.addEventListener('keydown',event=>{
  #|   if(drag&&event.key==='Escape'){event.preventDefault();event.stopImmediatePropagation();finish(true);return;}
  #|   const el=handle(event.target);if(!el?.getClientRects().length)return;
  #|   const root=resizeRoot(el),step=event.shiftKey?32:8,current=currentWidth(root);
  #|   if(['ArrowLeft','ArrowRight','Home','End'].includes(event.key)){
  #|     event.preventDefault();const {min,max}=limits(root),width=event.key==='Home'?min:event.key==='End'?max:clamp(current+(event.key==='ArrowLeft'?-step:step),min,max);
  #|     if(width!==current){resized(width);requestAnimationFrame(()=>sync(el));}
  #|   }else if(event.key==='Enter'){event.preventDefault();reset();requestAnimationFrame(()=>sync(el));}
  #| },options);
  #| document.addEventListener('dblclick',event=>{const el=handle(event.target);if(el){event.preventDefault();reset();requestAnimationFrame(()=>sync(el));}},options);
  #| return()=>{finish(true);abort.abort();mounts.disconnect();navSize.disconnect();};
  #|}
