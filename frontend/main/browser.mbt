///|
extern "js" fn saved_language() -> String =
  #|() => { try { return localStorage.getItem('ourdocs.language') || 'en'; } catch { return 'en'; } }

///|
extern "js" fn apply_language(language : String, tag : String) -> Unit =
  #|(language, tag) => { document.documentElement.lang = tag; try { localStorage.setItem('ourdocs.language', language); } catch {} }

///|
extern "js" fn pathname() -> String =
  #|() => window.location.pathname

///|
extern "js" fn encoded(value : String) -> String =
  #|(value) => encodeURIComponent(value)

///|
extern "js" fn short_date(value : String, language : String) -> String =
  #|(value, language) => { const date = new Date(value); return Number.isNaN(date.getTime()) ? value : new Intl.DateTimeFormat(language, { month: 'short', day: 'numeric', year: 'numeric',...(window[Symbol.for('ourdocs.timezone')]&&window[Symbol.for('ourdocs.timezone')]!=='system'?{timeZone:window[Symbol.for('ourdocs.timezone')]}:{}) }).format(date); }

///|
extern "js" fn local_datetime(
  value : String,
  locale : String,
  time_style : String,
) -> String =
  #|(value, locale, timeStyle) => {
  #|  const date = new Date(value);
  #|  if (!Number.isFinite(date.getTime())) return value;
  #|  const zone = window[Symbol.for('ourdocs.timezone')];
  #|  return new Intl.DateTimeFormat(locale, {
  #|    dateStyle: 'medium',
  #|    timeStyle,
  #|    timeZone: zone && zone !== 'system' ? zone : undefined,
  #|  }).format(date);
  #|}

///|
extern "js" fn document_title_collator(
  tag : String,
) -> (String, String) -> Int32 =
  #|(tag) => new Intl.Collator(tag, { numeric: true, sensitivity: 'accent' }).compare

///|
// Keep browser interop small: transport, URL, locale storage, and date formatting.
extern "js" fn fetch_response(
  path : String,
  method_ : String,
  body : String,
  owner : String,
) -> @js.Promise[String] =
  #|(path, method, body, owner) => fetch(path, { method, credentials: 'same-origin', headers: { 'Content-Type': 'application/json', 'X-Ourdocs-Request': '1', ...(owner ? {'X-Ourdocs-User':owner} : {}) }, body: method === 'GET' ? undefined : body, signal: AbortSignal.timeout(10000) }).then(async response => JSON.stringify({ status: response.status, data: response.status === 204 ? null : await response.json() })).catch(() => JSON.stringify({ status: 0, data: null }))

///|
fn request(
  path : String,
  method_ : String,
  body : Json,
  emit : @rabbita.Emit[Response],
  owner~ : String = "",
) -> @rabbita.Cmd {
  @rabbita.perform(response => emit(response), () => {
    try {
      let text = fetch_response(path, method_, body.stringify(), owner).wait()
      @json.from_json(@json.parse(text))
    } catch {
      _ => { status: 0, data: Json::null(), }
    }
  })
}

///|
fn response_error(response : Response) -> String {
  if response.status == 0 {
    "network"
  } else if response.status == 404 {
    "missing"
  } else {
    "server"
  }
}

///|
extern "js" fn document_request_id() -> String =
  #|() => Array.from(crypto.getRandomValues(new Uint8Array(16)), byte => byte.toString(16).padStart(2, '0')).join('')

///|
extern "js" fn focus_title_input(at_end : Bool) -> Unit =
  #|(atEnd) => { const input = document.getElementById('document-title-input'); if (!input) return; input.focus(); if(atEnd)input.setSelectionRange(input.value.length,input.value.length);else input.select(); }

///|
extern "js" fn title_input_value() -> String =
  #|() => document.getElementById('document-title-input')?.value || ''

///|
extern "js" fn focus_title_heading() -> Unit =
  #|() => document.querySelector('.document-title-button')?.focus()

///|
extern "js" fn prepare_offline_shell() -> Unit =
  #|() => {
  #| if (!('serviceWorker' in navigator) || !crypto.subtle) return;
  #| const pageUrl = new URL(location.href);
  #| if (pageUrl.searchParams.has('__ourdocs_shell')) {
  #|   pageUrl.searchParams.delete('__ourdocs_shell');
  #|   history.replaceState(history.state, '', pageUrl);
  #| }
  #| const pageBuild=document.querySelector('meta[name="ourdocs-build"]')?.content;
  #| if (/^[a-f0-9]{64}$/.test(pageBuild||'')) {
  #|   const state=window[Symbol.for('ourdocs.shell-update')]={installing:'',ready:'',failed:'',checking:false,resetting:false};
  #|   let recheck=false, target='', attempted=false;
  #|   const check=async()=>{
  #|     if (document.hidden || state.resetting) return;
  #|     if(state.checking){recheck=true;return;}state.checking=true;
  #|     try{
  #|       const response=await fetch('/shell.json?__ourdocs_shell=1',{cache:'no-store',signal:AbortSignal.timeout(10000)});
  #|       if(!response.ok || state.resetting)return;
  #|       const manifest=await response.json(), build=manifest.build;
  #|       if(manifest.version!==3||!/^[a-f0-9]{64}$/.test(build||'') || state.resetting)return;
  #|       if(target!==build){target=build;attempted=false;state.ready='';state.failed='';}
  #|       const workerUrl = '/offline-worker.js?release='+build;
  #|       const matches = worker => worker?.state==='activated' && new URL(worker.scriptURL).searchParams.get('release')===build;
  #|       const complete=()=>new Promise(resolve=>{
  #|         const worker=navigator.serviceWorker.controller;
  #|         if(!matches(worker))return resolve(false);
  #|         const channel=new MessageChannel(),timeout=setTimeout(()=>{channel.port1.close();resolve(false);},2000);
  #|         channel.port1.onmessage=event=>{clearTimeout(timeout);channel.port1.close();resolve(event.data===true);};
  #|         worker.postMessage({kind:'SHELL_READY',build},[channel.port2]);
  #|       });
  #|       const ready=()=>{state.ready=build!==pageBuild?build:'';state.failed='';};
  #|       if(await complete()){ready();return;}
  #|       state.ready='';
  #|       if(state.resetting || attempted)return;
  #|       attempted=true;
  #|       state.installing=build!==pageBuild ? build : '';
  #|       try {
  #|         const registration=await navigator.serviceWorker.register(workerUrl,{scope:'/',updateViaCache:'none'});
  #|         const candidate=registration.installing||registration.waiting||registration.active;
  #|         const deadline=Date.now()+45000;
  #|         while(!state.resetting && Date.now()<deadline && candidate?.state!=='redundant'){
  #|           if(await complete()){ready();return;}
  #|           await new Promise(resolve=>setTimeout(resolve,250));
  #|         }
  #|       } catch {}
  #|       if(!state.resetting){
  #|         state.ready='';
  #|         state.failed=build!==pageBuild?build:'';
  #|       }
  #|     }catch(_){}finally{state.installing='';state.checking=false;if(recheck){recheck=false;void check();}}
  #|   };
  #|   check();setInterval(check,60000);
  #|   addEventListener('online',check);
  #|   document.addEventListener('visibilitychange',()=>{if(!document.hidden)check();});
  #|   return;
  #| }
  #| const files = ['/index.html', '/app.js', '/styles.css', '/editor.css', '/favicon.svg', '/syntax/v1/manifest.json'];
  #| Promise.all(files.map(async path => {
  #|     const response = await fetch(path + '?__ourdocs_shell=1', {cache:'no-cache', signal:AbortSignal.timeout(10000)});
  #|     if (!response.ok) throw new Error('Incomplete shell');
  #|     const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', await response.arrayBuffer()));
  #|     return Array.from(hash, byte => byte.toString(16).padStart(2, '0')).join('');
  #|   })).then(async hashes => {
  #|     const build = hashes.join('');
  #|     await navigator.serviceWorker.register('/offline-worker.js?build=' + build, {scope:'/'});
  #|   }).catch(() => {});
  #|}
