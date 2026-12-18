///|
/// DOM registration, native popovers and anchor geometry stay in the adapter;
/// MoonBit owns reveal delays, dismissal and pointer/focus ownership.
extern "js" fn attach(callback : (String) -> Unit) -> () -> Unit =
  #|callback=>{
  #| const registry=Symbol.for('ourdocs.tooltip.v1');
  #| document[registry]?.stop();
  #| const abort=new AbortController(),options={signal:abort.signal},records=new Map(),elements=new WeakMap();
  #| const native='popover' in HTMLElement.prototype;
  #| const anchored=CSS.supports('anchor-name','--tooltip')&&CSS.supports('top','anchor(top)')&&CSS.supports('position-try-fallbacks','flip-block');
  #| let counter=0,current=null,hovered=null,focused=null,frame=0,stopped=false,keyboard=true;
  #| const send=(kind,target='')=>{if(!stopped)callback(JSON.stringify({kind,target}));};
  #| const normalize=text=>(text||'').replace(/\s+/g,' ').trim();
  #| const nameOf=(el,ownedLabel=false)=>{
  #|   const labelled=ownedLabel?null:el.getAttribute('aria-labelledby');
  #|   if(labelled)return normalize(labelled.split(/\s+/).map(id=>document.getElementById(id)?.textContent||'').join(' '));
  #|   if(el.hasAttribute('aria-label'))return normalize(el.getAttribute('aria-label'));
  #|   if(el.labels?.length)return normalize([...el.labels].map(label=>label.textContent).join(' '));
  #|   if(el.matches('img,input[type=image]'))return normalize(el.getAttribute('alt'));
  #|   const copy=el.cloneNode(true);copy.querySelectorAll('[aria-hidden=true],script,style').forEach(node=>node.remove());
  #|   copy.querySelectorAll('img[alt]').forEach(img=>img.replaceWith(document.createTextNode(img.alt)));
  #|   return normalize(copy.textContent);
  #| };
  #| const clearAria=record=>{
  #|   if(record.aria&&record.el.getAttribute(record.aria)===record.tip.id)record.el.removeAttribute(record.aria);
  #|   record.aria='';
  #| };
  #| const describe=record=>{
  #|   const el=record.el,old=record.aria;
  #|   if(old&&el.getAttribute(old)!==record.tip.id)record.aria='';
  #|   const authored=key=>el.hasAttribute(key)&&!(record.aria===key&&el.getAttribute(key)===record.tip.id);
  #|   const name=nameOf(el,record.aria==='aria-labelledby');
  #|   let attribute='';
  #|   if(!name&&el.matches('button,a[href],input,select,textarea,[role=button],[role=link],[role=checkbox],[role=radio]')&&!authored('aria-labelledby')&&!authored('aria-label'))attribute='aria-labelledby';
  #|   else if(name&&name!==normalize(record.text)&&!authored('aria-describedby')&&!el.hasAttribute('aria-description'))attribute='aria-describedby';
  #|   if(record.aria!==attribute){clearAria(record);record.aria=attribute;}
  #|   if(attribute&&el.getAttribute(attribute)!==record.tip.id)el.setAttribute(attribute,record.tip.id);
  #| };
  #| const clearAnchor=record=>{
  #|   if(!record.anchorStyle)return;
  #|   const style=record.el.style;
  #|   if(style.getPropertyValue('anchor-name')===record.anchorStyle.assigned){
  #|     if(record.anchorStyle.value)style.setProperty('anchor-name',record.anchorStyle.value,record.anchorStyle.priority);
  #|     else style.removeProperty('anchor-name');
  #|   }
  #|   record.anchorStyle=null;
  #| };
  #| const hide=()=>{
  #|   const record=current;current=null;if(!record)return;
  #|   if(native&&record.tip.matches(':popover-open'))record.tip.hidePopover();
  #|   record.tip.removeAttribute('data-fallback-open');clearAnchor(record);
  #| };
  #| const remove=record=>{
  #|   records.delete(record.key);elements.delete(record.el);
  #|   if(current===record)hide();
  #|   if(hovered===record)hovered=null;if(focused===record)focused=null;
  #|   clearAria(record);record.tip.remove();send('gone',record.key);
  #| };
  #| const register=el=>{
  #|   if(!(el instanceof HTMLElement)||el.closest('[data-ui-tooltip]'))return null;
  #|   const text=el.getAttribute('data-tooltip')||'';
  #|   let record=elements.get(el);
  #|   if(!normalize(text)){if(record)remove(record);return null;}
  #|   if(!record){
  #|     const key=String(++counter),tip=document.createElement('div');tip.id='ourdocs-tooltip-'+key;tip.className='ui-tooltip';tip.dataset.uiTooltip=key;tip.setAttribute('role','tooltip');
  #|     if(native)tip.setAttribute('popover','hint');
  #|     const parent=el.closest('dialog')||document.body;parent.append(tip);
  #|     record={key,el,tip,text:'',aria:'',anchorStyle:null};records.set(key,record);elements.set(el,record);
  #|   }
  #|   if(record.text!==text){record.text=text;record.tip.textContent=text;}
  #|   describe(record);return record;
  #| };
  #| const scan=node=>{if(!(node instanceof Element))return;if(node.matches('[data-tooltip]'))register(node);node.querySelectorAll('[data-tooltip]').forEach(register);};
  #| const target=node=>{
  #|   if(!(node instanceof Element))return null;
  #|   const tip=node.closest('[data-ui-tooltip]');if(tip)return records.get(tip.dataset.uiTooltip)||null;
  #|   const el=node.closest('[data-tooltip]');return el?register(el):null;
  #| };
  #| const blocked=()=>document.documentElement.matches('.editor-is-dragging,.editor-resizing-table,.editor-filling-table,.editor-reordering-table,.sidebar-is-resizing')||!!document.querySelector('[data-list-dragging]');
  #| const eligible=record=>{const el=record.el,rect=el.getBoundingClientRect();return el.isConnected&&!el.closest('[hidden],[inert]')&&rect.width>0&&rect.height>0&&getComputedStyle(el).visibility!=='hidden'&&getComputedStyle(el).opacity!=='0';};
  #| const retire=record=>{if(current===record)hide();if(hovered===record)hovered=null;if(focused===record)focused=null;send('gone',record.key);};
  #| const position=()=>{
  #|   frame=0;const record=current;if(!record)return;
  #|   const rect=record.el.getBoundingClientRect(),tip=record.tip;
  #|   if(!eligible(record)){retire(record);return;}
  #|   if(anchored){
  #|     const style=record.el.style,name='--ourdocs-tooltip-'+record.key;
  #|     if(!record.anchorStyle||style.getPropertyValue('anchor-name')!==record.anchorStyle.assigned){
  #|       const value=style.getPropertyValue('anchor-name'),priority=style.getPropertyPriority('anchor-name'),existing=getComputedStyle(record.el).anchorName;
  #|       const assigned=(existing&&existing!=='none'?existing+', ':'')+name;
  #|       record.anchorStyle={value,priority,assigned};style.setProperty('anchor-name',assigned);
  #|     }
  #|     tip.style.setProperty('--tooltip-anchor',name);
  #|   }
  #|   const box=tip.getBoundingClientRect();tip.style.setProperty('--tooltip-width',box.width+'px');
  #|   if(!anchored){tip.style.left=Math.max(8,Math.min(rect.left+(rect.width-box.width)/2,innerWidth-box.width-8))+'px';tip.style.top=Math.max(8,rect.top-box.height-6>=8?rect.top-box.height-6:Math.min(rect.bottom+6,innerHeight-box.height-8))+'px';}
  #|   tip.style.visibility='visible';
  #| };
  #| const schedule=()=>{if(current&&!frame)frame=requestAnimationFrame(position);};
  #| const sync=key=>{
  #|   const record=records.get(key);if(!record){hide();return;}
  #|   if(!eligible(record)||!record.el.matches(':hover')&&!(focused===record&&record.el.contains(document.activeElement))){retire(record);return;}
  #|   if(blocked()){hide();send('dismiss');return;}
  #|   if(current===record){position();return;}
  #|   hide();current=record;
  #|   const tip=record.tip;tip.dataset.positioning=anchored?'anchor':'fallback';tip.style.visibility='hidden';
  #|   if(native)tip.showPopover();else tip.setAttribute('data-fallback-open','');
  #|   position();
  #| };
  #| const on=(host,type,handler,extra={})=>host.addEventListener(type,handler,{...options,...extra});
  #| on(document,'pointerover',event=>{
  #|   if(event.pointerType==='touch'||event.buttons||blocked())return;
  #|   const record=target(event.target);if(record===target(event.relatedTarget))return;
  #|   if(record){hovered=record;send('hover',record.key);}
  #| });
  #| on(document,'pointerout',event=>{
  #|   const record=target(event.target);if(!record||record===target(event.relatedTarget))return;
  #|   if(hovered===record)hovered=null;send('leave',record.key);
  #| });
  #| on(document,'focusin',event=>{
  #|   if(blocked()||!keyboard)return;
  #|   const record=target(event.target);if(record){focused=record;send('focus',record.key);}
  #| });
  #| on(document,'focusout',event=>{const record=target(event.target);if(record&&record!==target(event.relatedTarget)){if(focused===record)focused=null;send('blur',record.key);}});
  #| on(window,'keydown',event=>{
  #|   keyboard=true;
  #|   if(event.key==='Escape'){const visible=!!current;send('dismiss');if(visible){event.preventDefault();event.stopImmediatePropagation();}}
  #|   else if(event.key==='Enter'||event.key===' '){hide();send('dismiss');}
  #| },{capture:true});
  #| on(window,'pointerdown',()=>{keyboard=false;hide();send('dismiss');},{capture:true});
  #| on(window,'blur',()=>{hide();send('dismiss');});
  #| on(document,'pointercancel',()=>{hide();send('dismiss');},{capture:true});
  #| on(window,'resize',schedule);
  #| if(!anchored)on(window,'scroll',schedule,{capture:true,passive:true});
  #| on(document,'toggle',event=>{if(event.target===current?.tip&&event.newState==='closed'){clearAnchor(current);current=null;send('dismiss');}},{capture:true});
  #| const observer=new MutationObserver(changes=>{
  #|   let removed=false;
  #|   for(const change of changes){
  #|     if(change.target.closest?.('[data-ui-tooltip]'))continue;
  #|     if(change.type==='childList'){for(const node of change.addedNodes)scan(node);removed ||= change.removedNodes.length>0;const el=change.target.closest?.('[data-tooltip]');if(el)register(el);}
  #|     else if(change.target.matches('[data-tooltip]'))register(change.target);
  #|     else if(change.attributeName==='data-tooltip'){const record=elements.get(change.target);if(record)remove(record);}
  #|   }
  #|   if(removed)for(const record of records.values())if(!record.el.isConnected)remove(record);
  #|   for(const record of new Set([current,hovered,focused]))if(record&&!eligible(record))retire(record);
  #|   if(blocked()&&(current||hovered||focused)){hide();send('dismiss');}
  #|   schedule();
  #| });
  #| observer.observe(document.documentElement,{childList:true,subtree:true,attributes:true,attributeFilter:['data-tooltip','aria-label','aria-labelledby','aria-describedby','class','style','hidden','inert','data-list-dragging']});
  #| scan(document.body);
  #| const stop=()=>{stopped=true;abort.abort();observer.disconnect();cancelAnimationFrame(frame);hide();for(const record of records.values()){clearAria(record);record.tip.remove();}records.clear();delete document[registry];};
  #| document[registry]={sync,stop};return stop;
  #|}

///|
extern "js" fn sync(target : String) -> Unit =
  #|target=>document[Symbol.for('ourdocs.tooltip.v1')]?.sync(target)
