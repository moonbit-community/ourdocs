///|
extern "js" fn publish(scope : String, raw : String) -> Unit =
  #|(scope,raw)=>document.dispatchEvent(new CustomEvent(scope?'ourdocs-toast:'+scope:'ourdocs-toast',{detail:raw}))

///|
/// Native top-layer presentation and focus restoration; queue policy is MoonBit.
extern "js" fn attach(
  scope : String,
  region : String,
  callback : (String) -> Unit,
) -> () -> Unit =
  #|(scope,region,callback)=>{
  #| const abort=new AbortController(),options={signal:abort.signal};
  #| const root=()=>document.getElementById(region);
  #| let prior=null,suspended=false;
  #| const send=(kind,id='',duration=0)=>callback(JSON.stringify({kind,id,duration,message:'',tone:'Info'}));
  #| document.addEventListener(scope?'ourdocs-toast:'+scope:'ourdocs-toast',event=>{if(!root()?.contains(document.activeElement))prior=document.activeElement;callback(event.detail);},options);
  #| for(const [name,kind,enter] of [['pointerover','hover',true],['pointerout','hover',false],['focusin','focus',true],['focusout','focus',false]]){
  #|   document.addEventListener(name,event=>{
  #|     const item=event.target.closest?.('[data-toast-id]');
  #|     if(!item||!root()?.contains(item)||item.contains(event.relatedTarget))return;
  #|     send(kind,item.dataset.toastId,enter?1:0);
  #|   },options);
  #| }
  #| document.addEventListener('pointerdown',event=>{
  #|   const close=event.target.closest?.('[data-toast-dismiss]');if(close&&root()?.contains(close))event.preventDefault();
  #| },options);
  #| document.addEventListener('click',event=>{
  #|   const action=event.target.closest?.('[data-toast-action]');
  #|   if(action&&root()?.contains(action))document.dispatchEvent(new CustomEvent('ourdocs-toast-action',{detail:action.dataset.toastAction}));
  #|   const close=event.target.closest?.('[data-toast-dismiss]');if(!close||!root()?.contains(close)||!close.contains(document.activeElement))return;
  #|   const items=[...root().querySelectorAll('[data-toast-dismiss]')],next=items.find(item=>item!==close);
  #|   (next||prior)?.focus?.({preventScroll:true});
  #| },{...options,capture:true});
  #| const modal=()=>[...document.querySelectorAll('dialog:modal')].some(dialog=>!dialog.contains(root()));
  #| const update=()=>{const next=modal();if(next!==suspended){suspended=next;send('suspend','',next?1:0);}};
  #| const observer=new MutationObserver(update);observer.observe(document.body,{childList:true,subtree:true,attributes:true,attributeFilter:['open']});
  #| document.addEventListener('beforetoggle',event=>{if(event.target.matches?.('dialog'))queueMicrotask(update);},{...options,capture:true});
  #| update();
  #| return()=>{observer.disconnect();abort.abort();const panel=root();if(panel&&'popover' in HTMLElement.prototype&&panel.matches(':popover-open'))panel.hidePopover();};
  #|}

///|
extern "js" fn sync(
  region : String,
  announcer : String,
  open : Bool,
  announcement : String,
) -> Unit =
  #|(region,announcer,open,message)=>{
  #| const panel=document.getElementById(region);if(!panel)return;
  #| if('popover' in HTMLElement.prototype){if(open&&!panel.matches(':popover-open'))panel.showPopover();else if(!open&&panel.matches(':popover-open'))panel.hidePopover();}
  #| else panel.toggleAttribute('data-open',open);
  #| if(!message)return;
  #| if(typeof document.ariaNotify==='function')document.ariaNotify(message,{priority:'normal'});
  #| else{const live=document.getElementById(announcer);if(live){live.textContent='';requestAnimationFrame(()=>{if(live.isConnected)live.textContent=message;});}}
  #|}

///|
pub extern "js" fn listen_action(
  id : String,
  action : () -> Unit,
) -> () -> Unit =
  #|(id,action)=>{
  #| const handle=event=>{if(event.detail===id)action();};
  #| document.addEventListener('ourdocs-toast-action',handle);
  #| return ()=>document.removeEventListener('ourdocs-toast-action',handle);
  #|}
