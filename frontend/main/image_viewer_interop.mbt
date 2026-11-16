///|
#external
priv type ImageViewerBridge

///|
/// Native dialog lifecycle, measurements and pointer events only. MoonBit owns
/// image identity, navigation, zoom bounds, pan constraints, and loading state.
extern "js" fn listen_image_viewer(
  id : String,
  editor : () -> String,
  callback : (String) -> Unit,
) -> ImageViewerBridge =
  #|(id,editor,callback)=>{
  #| const abort=new AbortController(),options={signal:abort.signal},registry=document[Symbol.for('ourdocs.image-viewers.v1')] ||= new Map();
  #| let dialog=null,observer=null,stage=null,size='',gesture=null,pressedOutside=false;
  #| const pointers=new Map();
  #| const send=(kind,data={})=>callback(JSON.stringify({kind,x:0,y:0,width:0,height:0,value:0,source:'',...data}));
  #| const local=(x,y)=>{const box=stage.getBoundingClientRect();return{x:x-box.left-box.width/2,y:y-box.top-box.height/2};};
  #| const measure=()=>{if(!dialog?.open||!stage)return;const box=stage.getBoundingClientRect(),key=box.width+':'+box.height;if(box.width>0&&box.height>0&&size!==key){size=key;send('size',{width:box.width,height:box.height});}};
  #| const reset=()=>{pointers.clear();gesture=null;stage?.removeAttribute('data-panning');};
  #| const outside=event=>{const box=dialog.getBoundingClientRect();return event.clientX<box.left||event.clientX>box.right||event.clientY<box.top||event.clientY>box.bottom;};
  #| const close=()=>{if(dialog?.open)dialog.close();};
  #| const attach=()=>{
  #|  const next=document.getElementById(id);if(!next||next===dialog)return;
  #|  observer?.disconnect();dialog=next;stage=dialog.querySelector('[data-viewer-stage]');
  #|  observer=new ResizeObserver(measure);observer.observe(stage);
  #|  dialog.addEventListener('close',()=>{reset();size='';dialog.removeAttribute('data-hover-lock');dialog.returnValue='';send('close');},options);
  #|  dialog.addEventListener('click',event=>{const button=event.target.closest('[data-viewer-action]');if(!button||button.disabled)return;event.preventDefault();const action=button.dataset.viewerAction;if(action==='close')close();else send(action);},options);
  #|  dialog.addEventListener('keydown',event=>{if(event.isComposing||event.altKey||event.ctrlKey||event.metaKey)return;const action=event.key==='ArrowLeft'?'previous':event.key==='ArrowRight'?'next':event.key==='+'||event.key==='='?'zoom-in':event.key==='-'?'zoom-out':event.key==='0'?'fit':event.key==='1'?'actual':null;if(action){event.preventDefault();event.stopPropagation();send(action);}else if(['Backspace','Delete','ArrowUp','ArrowDown','PageUp','PageDown','Home','End'].includes(event.key)||(event.key===' '&&!event.target.closest('button'))){event.preventDefault();}},options);
  #|  for(const kind of ['load','error'])dialog.addEventListener(kind,event=>{const image=event.target;if(!image.matches?.('[data-viewer-image]'))return;send(kind,{source:image.getAttribute('src'),width:image.naturalWidth||0,height:image.naturalHeight||0});},{...options,capture:true});
  #|  dialog.addEventListener('pointerdown',event=>{pressedOutside=outside(event);},options);
  #|  if(!('closedBy' in HTMLDialogElement.prototype))dialog.addEventListener('pointerup',event=>{if(pressedOutside&&outside(event))close();},options);
  #|  stage.addEventListener('wheel',event=>{event.preventDefault();send('wheel',{...local(event.clientX,event.clientY),value:event.deltaY*(event.deltaMode===1?16:event.deltaMode===2?stage.clientHeight:1)});},{...options,passive:false});
  #|  stage.addEventListener('dblclick',event=>{const image=stage.querySelector('[data-viewer-image]'),box=image?.getBoundingClientRect();if(!box||event.target.closest('button')||event.clientX<box.left||event.clientX>box.right||event.clientY<box.top||event.clientY>box.bottom)return;event.preventDefault();send('toggle',local(event.clientX,event.clientY));},options);
  #|  stage.addEventListener('pointerdown',event=>{if(event.button!==0||event.target.closest('button'))return;event.preventDefault();pointers.set(event.pointerId,{x:event.clientX,y:event.clientY});stage.setPointerCapture(event.pointerId);gesture={x:event.clientX,y:event.clientY,moved:false,blank:event.target===stage};if(stage.dataset.canPan==='true')stage.dataset.panning='';},options);
  #|  stage.addEventListener('pointermove',event=>{const previous=pointers.get(event.pointerId);if(!previous)return;const next={x:event.clientX,y:event.clientY};if(pointers.size===2){const other=[...pointers.entries()].find(([key])=>key!==event.pointerId)?.[1];if(other){const before=Math.hypot(previous.x-other.x,previous.y-other.y),after=Math.hypot(next.x-other.x,next.y-other.y);if(before>0)send('wheel',{...local((next.x+other.x)/2,(next.y+other.y)/2),value:(1-after/before)*500});}if(gesture)gesture.moved=true;}else{if(gesture&&Math.hypot(next.x-gesture.x,next.y-gesture.y)>4)gesture.moved=true;send('pan',{x:next.x-previous.x,y:next.y-previous.y});}pointers.set(event.pointerId,next);},options);
  #|  stage.addEventListener('pointerup',event=>{const click=gesture&&!gesture.moved&&gesture.blank&&pointers.size===1;pointers.delete(event.pointerId);if(!pointers.size)reset();if(click)close();},options);
  #|  for(const kind of ['pointercancel','lostpointercapture'])stage.addEventListener(kind,reset,options);
  #| };
  #| const bridge={sync(open){attach();if(!dialog)return;if(open&&!dialog.open){const invoker=[...(document.getElementById(editor())?.querySelectorAll('[data-image-view]')||[])].find(button=>button.dataset.imageView===dialog.dataset.imageViewer);invoker?.focus({preventScroll:true});dialog.showModal();dialog.dataset.hoverLock='';measure();}else if(!open&&dialog.open)dialog.close();if(open){measure();const image=dialog.querySelector('[data-viewer-image]');if(image?.complete&&image.naturalWidth&&dialog.dataset.viewerFailed!==String(true)&&dialog.dataset.viewerReady!=='true')send('load',{source:image.getAttribute('src'),width:image.naturalWidth,height:image.naturalHeight});}},stop(){observer?.disconnect();abort.abort();reset();if(dialog?.open)dialog.close();registry.delete(id);}};
  #| registry.set(id,bridge);return bridge;
  #| }

///|
extern "js" fn sync_image_viewer(id : String, open : Bool) -> Unit =
  #|(id,open)=>document[Symbol.for('ourdocs.image-viewers.v1')]?.get(id)?.sync(open)

///|
extern "js" fn stop_image_viewer(bridge : ImageViewerBridge) -> Unit =
  #|bridge=>bridge.stop()

///|
extern "js" fn retry_viewer_image(id : String) -> Unit =
  #|id=>{const image=document.getElementById(id)?.querySelector('[data-viewer-image]');if(image?.complete&&!image.naturalWidth)image.src=image.getAttribute('src');}
