///|
extern "js" fn pick_image_file() -> @js.Promise[@browser.ImageFile] =
  #|() => new Promise(resolve => {
  #| const input=document.createElement('input');input.type='file';input.accept='image/png,image/jpeg,image/webp';input.hidden=true;input.dataset.imagePicker='';document.body.append(input);
  #| const finish=file=>{input.remove();resolve(file||{size:0,type:'',name:''});};
  #| input.addEventListener('change',()=>finish(input.files?.[0]),{once:true});input.addEventListener('cancel',()=>finish(null),{once:true});input.click();
  #| })

///|
extern "js" fn image_file_size(file : @browser.ImageFile) -> Double =
  #|file => file.size

///|
#external
priv type ImageTransfer

///|
extern "js" fn image_transfer() -> ImageTransfer =
  #|() => new AbortController()

///|
extern "js" fn stop_image_transfer(transfer : ImageTransfer) -> Unit =
  #|transfer => transfer.abort()

///|
extern "js" fn image_transfer_stopped(transfer : ImageTransfer) -> Bool =
  #|transfer => transfer.signal.aborted

///|
extern "js" fn image_file_info(
  file : @browser.ImageFile,
  transfer : ImageTransfer,
) -> @js.Promise[String] =
  #|async (file,transfer) => {
  #| const {signal} = transfer;
  #| if (signal.aborted) throw signal.reason;
  #| const url=URL.createObjectURL(file), image=new Image();
  #| let timer, stop;
  #| try {
  #|   const dimensions=await new Promise((resolve,reject)=>{
  #|     stop=()=>reject(signal.reason);
  #|     signal.addEventListener('abort',stop,{once:true});
  #|     image.onload=()=>resolve({width:image.naturalWidth,height:image.naturalHeight});
  #|     image.onerror=()=>reject(new Error('Image dimensions unavailable'));
  #|     timer=setTimeout(()=>reject(new Error('Image dimensions timed out')),10000);
  #|     image.src=url;
  #|   });
  #|   const bytes=await file.arrayBuffer();
  #|   if (signal.aborted) throw signal.reason;
  #|   const digest=await crypto.subtle.digest('SHA-256',bytes);
  #|   return JSON.stringify({name:file.name,size:file.size,prefix:Array.from(new Uint8Array(bytes,0,Math.min(12,bytes.byteLength))),dimensions,sha256:Array.from(new Uint8Array(digest),byte=>byte.toString(16).padStart(2,'0')).join('')});
  #| }finally{clearTimeout(timer);signal.removeEventListener('abort',stop);image.onload=image.onerror=null;image.removeAttribute('src');URL.revokeObjectURL(url);}
  #| }

///|
extern "js" fn upload_image_file(
  path : String,
  file : @browser.ImageFile,
  owner : String,
  progress : (Int32) -> Unit,
  transfer : ImageTransfer,
) -> @js.Promise[String] =
  #|(path,file,owner,progress,transfer)=>new Promise(resolve=>{
  #| const {signal} = transfer;
  #| const failed = {status:0,data:null};
  #| if (signal.aborted) { resolve(JSON.stringify(failed)); return; }
  #| const request=new XMLHttpRequest();request.open('PUT',path);request.timeout=125000;
  #| const stop=()=>request.abort();
  #| const finish=result=>{signal.removeEventListener('abort',stop);resolve(JSON.stringify(result));};
  #| signal.addEventListener('abort',stop,{once:true});
  #| for(const [key,value]of Object.entries({'X-Ourdocs-Request':'1','X-Ourdocs-User':owner,'Content-Type':'application/octet-stream'}))request.setRequestHeader(key,value);
  #| request.upload.onprogress=event=>{if(event.lengthComputable)progress(Math.min(100,Math.round(event.loaded/event.total*100)));};
  #| request.onload=()=>{let data=null;try{data=JSON.parse(request.responseText);}catch{}finish({status:request.status,data});};
  #| request.onerror=request.ontimeout=request.onabort=()=>finish(failed);
  #| request.send(file);
  #| })

///|
extern "js" fn prepare_image_response(
  path : String,
  owner : String,
) -> @js.Promise[String] =
  #|(path,owner) => fetch(path,{method:'POST',credentials:'same-origin',headers:{'X-Ourdocs-Request':'1','X-Ourdocs-User':owner},signal:AbortSignal.timeout(35000)}).then(async response=>JSON.stringify({status:response.status,data:await response.json()})).catch(()=>JSON.stringify({status:0,data:null}))

///|
extern "js" fn visible_image_ids(editor : String) -> String =
  #|id => JSON.stringify(document.hidden?[]:[...(document.getElementById(id)?.querySelectorAll('[data-image-attachment]')||[])].filter(el=>{const r=el.getBoundingClientRect();return r.bottom>=-400&&r.top<=innerHeight+400;}).map(el=>({block:el.dataset.blockId,attachment:el.dataset.imageAttachment})))

///|
#external
priv type ImageEvents

///|
extern "js" fn listen_images(
  editor : () -> String,
  callback : (String, String, String) -> Unit,
) -> ImageEvents =
  #|(editorId,callback) => {
  #| const abort=new AbortController(),options={capture:true,signal:abort.signal};
  #| for(const kind of ['load','error'])document.addEventListener(kind,event=>{const el=event.target;if(el?.matches?.('[data-image-source]')&&!el.src.startsWith('blob:')&&document.getElementById(editorId())?.contains(el))callback(el.dataset.imageSource,el.closest('[data-block-id]')?.dataset.blockId||'',kind);},options);
  #| // The editor captures pointer events for atomic selection. Use the native
  #| // second mouse press before capture retargets dblclick to the input root.
  #| document.addEventListener('mousedown',event=>{const image=event.target.closest?.('[data-image-attachment]');if(event.button!==0||event.detail!==2||event.target.closest('button')||!image||!document.getElementById(editorId())?.contains(image))return;event.preventDefault();event.stopImmediatePropagation();callback(image.dataset.imageAttachment,image.dataset.blockId,'view');},options);
  #| addEventListener('online',()=>callback('','','wake'),{signal:abort.signal});document.addEventListener('visibilitychange',()=>{if(!document.hidden)callback('','','wake');},{signal:abort.signal});
  #| return abort;
  #| }

///|
extern "js" fn stop_image_events(events : ImageEvents) -> Unit =
  #|events => events.abort()

///|
extern "js" fn now_ms() -> Double =
  #|() => performance.now()

///|
extern "js" fn empty_image_file() -> @browser.ImageFile =
  #|() => ({size:0,type:'',name:''})

///|
/// Download original bytes through the authenticated proxy, never a stored URL.
extern "js" fn download_image_file(
  path : String,
  owner : String,
) -> @js.Promise[Bool] =
  #|async(path,owner)=>{
  #| let url;
  #| try{
  #|  const options={credentials:'same-origin',headers:{'X-Ourdocs-Request':'1','X-Ourdocs-User':owner},signal:AbortSignal.timeout(35000)};
  #|  const metadata=await fetch(path,options);if(!metadata.ok)return false;const attachment=await metadata.json();
  #|  const response=await fetch(path+'/content',{...options,signal:AbortSignal.timeout(35000)});if(!response.ok)return false;
  #|  const blob=await response.blob();url=URL.createObjectURL(blob);const link=document.createElement('a');
  #|  link.href=url;link.download=typeof attachment.filename==='string'?attachment.filename:'image';link.hidden=true;document.body.append(link);link.click();link.remove();
  #|  const released=url;setTimeout(()=>URL.revokeObjectURL(released),1000);url=null;return true;
  #| }catch{return false;}finally{if(url)URL.revokeObjectURL(url);}
  #| }

///|
/// A renewed proxy address can be identical. Reassign only failed elements so
/// already decoded instances of the same attachment keep their current pixels.
extern "js" fn reload_failed_image(editor : String, block : String) -> Unit =
  #|(id,block) => { for(const el of document.getElementById(id)?.querySelectorAll('[data-block-id]')||[]){if(el.dataset.blockId===block){const image=el.querySelector('[data-image-source]');if(image?.complete&&!image.naturalWidth)image.src=image.getAttribute('src');}} }

///|
extern "js" fn local_image_url(file : @browser.ImageFile) -> String =
  #|file => URL.createObjectURL(file)

///|
extern "js" fn release_image_url(url : String) -> Unit =
  #|url => URL.revokeObjectURL(url)

///|
extern "js" fn decode_uploaded_image(url : String) -> @js.Promise[Bool] =
  #|url=>new Promise(resolve=>{const image=new Image();let timer;const finish=ok=>{clearTimeout(timer);image.onload=image.onerror=null;resolve(ok);};image.onload=()=>finish(true);image.onerror=()=>finish(false);timer=setTimeout(()=>finish(false),30000);image.src=url;})
