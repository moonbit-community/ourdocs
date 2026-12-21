///|
/// Toolbar clipboard actions reuse the same fragment codec as native events.
fn clipboard_command(
  id : String,
  session : @collab.Session,
  action : String,
  done : @rabbita.Emit[Bool],
  receive_images : (String, Array[ImageFile]) -> @rabbita.Cmd?,
  clipboard_image : (String) -> ClipboardImageRequest?,
) -> @rabbita.Cmd {
  @cmd.custom_cmd(scheduler => {
    let view = session.view()
    if view.composing || (view.read_only && action != "copy") {
      scheduler.add(done(false))
      return
    }
    let document = view.snapshot.document
    let start = document.offset_of(view.snapshot.selection.anchor)
    let end = document.offset_of(view.snapshot.selection.focus)
    let (anchor, focus) = session.selection_range_anchors(start~, end~)
    let request = if action == "paste" {
      ""
    } else {
      clipboard_request(
        session,
        "{\"kind\":\"copy\",\"internal\":\"\",\"html\":\"\",\"text\":\"\",\"plain\":false}",
        clipboard_image~,
      )
    }
    let exported : ClipboardReply? = Some(@json.from_json(@json.parse(request))) catch {
      _ => None
    }
    if action != "paste" && (exported is None || !exported.unwrap().accepted) {
      scheduler.add(done(false))
      return
    }
    clipboard_exchange(action, request, clipboard_write, (raw, files) => {
      let result : ClipboardExchange = @json.from_json(@json.parse(raw)) catch {
        _ => { ok: false, internal: "", html: "", text: "", }
      }
      if !result.ok || !clipboard_connected(id) {
        scheduler.add(done(false))
        return
      }
      let current = session.view()
      if action == "copy" {
        scheduler.add(done(true))
        return
      }
      if current.read_only || current.composing {
        scheduler.add(done(false))
        return
      }
      guard session.resolve_selection(anchor, focus) is Some(selection) else {
        scheduler.add(done(false))
        return
      }
      let doc = current.snapshot.document
      let left = doc.offset_of(selection.anchor)
      let right = doc.offset_of(selection.focus)
      let selected = { ..current.snapshot, selection, }
      if action == "paste" &&
        result.internal.is_empty() &&
        (!result.html.is_empty() || files.length() > 0) {
        session.dispatch(Select(left, right))
        if receive_images(result.html, files.iter().to_array()) is Some(command) {
          scheduler.add(command)
          scheduler.add(done(true))
          return
        }
        session.dispatch(
          Select(
            doc.offset_of(current.snapshot.selection.anchor),
            doc.offset_of(current.snapshot.selection.focus),
          ),
        )
      }
      if action == "cut" {
        // Concurrent edits within the captured range invalidate deletion, even
        // though writing the originally requested clipboard data succeeded.
        if selected.fragment().map(fragment => fragment.to_json().stringify()) !=
          exported.map(data => data.internal) {
          scheduler.add(done(false))
          return
        }
        session.dispatch_group([Select(left, right), Insert("")])
        sync_bridge(id, wire(session.view()))
        reveal_caret(id)
        scheduler.add(done(true))
      } else if action == "paste" {
        let previous = current.snapshot.selection
        session.dispatch(Select(left, right))
        let request : ClipboardRequest = {
          kind: "paste",
          internal: result.internal,
          html: result.html,
          text: result.text,
          plain: false,
        }
        let reply : ClipboardReply = @json.from_json(
          @json.parse(clipboard_request(session, request.to_json().stringify())),
        ) catch {
          _ => empty_clipboard_reply
        }
        if !reply.accepted {
          session.dispatch(
            Select(
              doc.offset_of(previous.anchor),
              doc.offset_of(previous.focus),
            ),
          )
        }
        let updated = session.view()
        sync_bridge(id, wire(updated))
        if reply.accepted {
          if updated.snapshot.document != doc {
            reveal_caret(id)
          }
          notify_paste_options(id, reply.options)
        }
        scheduler.add(done(reply.accepted))
      } else {
        scheduler.add(done(false))
      }
    })
  })
}

///|
#derive(FromJson)
priv struct ClipboardExchange {
  ok : Bool
  internal : String
  html : String
  text : String
}

///|
/// Grid and text toolbars share browser permissions and MIME exchange.
pub fn write_clipboard_fragment(
  fragment : @core.Fragment,
  done : @rabbita.Emit[Bool],
  clipboard_image~ : (String) -> ClipboardImageRequest? = _ => None,
) -> @rabbita.Cmd {
  @cmd.custom_cmd(scheduler => {
    let encoded = encode_clipboard_fragment(fragment, clipboard_image~)
    clipboard_exchange("copy", encoded, clipboard_write, (raw, _) => {
      let result : ClipboardExchange? = Some(@json.from_json(@json.parse(raw))) catch {
        _ => None
      }
      let ok = result.map(value => value.ok).unwrap_or(false)
      if ok {
        remember_clipboard(fragment.to_json().stringify())
      }
      scheduler.add(done(ok))
    })
  })
}

///|
pub extern "js" fn remember_clipboard(raw : String) -> Unit =
  #|raw=>{document[Symbol.for('ourdocs.clipboard.fragment.v1')]=raw;document.dispatchEvent(new Event('ourdocs-clipboard-change'));}

///|
pub extern "js" fn cached_clipboard() -> String =
  #|()=>document[Symbol.for('ourdocs.clipboard.fragment.v1')]||''

///|
pub fn read_clipboard_fragment(
  done : @rabbita.Emit[@core.Fragment?],
) -> @rabbita.Cmd {
  read_clipboard_content(
    done.map(content => content.map(content => content.fragment)),
    rich_images=false,
  )
}

///|
pub fn read_clipboard_content(
  done : @rabbita.Emit[ClipboardContent?],
  rich_images~ : Bool,
) -> @rabbita.Cmd {
  @cmd.custom_cmd(scheduler => {
    clipboard_exchange("paste", "", clipboard_write, (raw, files) => {
      let result : ClipboardExchange? = Some(@json.from_json(@json.parse(raw))) catch {
        _ => None
      }
      let content = result.bind(value => {
        if !value.ok {
          return None
        }
        decode_clipboard_content(
          value.internal,
          value.html,
          files.iter().to_array(),
          rich_images,
        )
      })
      scheduler.add(done(content))
    })
  })
}

///|
pub extern "js" fn clipboard_event_files(
  event : ClipboardEvent,
) -> FixedArray[ImageFile] =
  #|event => {
  #|  const data = event.clipboardData;
  #|  const files = [...(data?.files || [])].filter(file => file.type.startsWith('image/'));
  #|  if (!files.length) for (const item of data?.items || []) {
  #|    if (item.kind !== 'file' || !item.type.startsWith('image/')) continue;
  #|    const file = item.getAsFile();
  #|    if (file) files.push(file);
  #|  }
  #|  return files;
  #|}

///|
extern "js" fn clipboard_connected(id : String) -> Bool =
  #|id=>!!document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.element?.isConnected

///|
#external
pub type ClipboardEvent

///|
#external
priv type ClipboardWrite

///|
/// Native copy keeps the synchronous formats available when image export fails.
pub fn copy_clipboard_event(event : ClipboardEvent, exported : String) -> Bool {
  write_native_clipboard(event, exported, clipboard_write)
}

///|
extern "js" fn write_native_clipboard(
  event : ClipboardEvent,
  exported : String,
  write : (String) -> ClipboardWrite,
) -> Bool =
  #|(event, exported, write) => {
  #|  const transfer = event.clipboardData;
  #|  const data = JSON.parse(exported);
  #|  if (!transfer || !data.accepted) return false;
  #|  try {
  #|    transfer.setData('text/plain', data.text);
  #|    transfer.setData('text/html', data.html.replace(/ data-ourdocs-image-slot="[0-9]+"/g, ''));
  #|  } catch { return false; }
  #|  try { transfer.setData('application/x-ourdocs-fragment+json', data.internal); } catch {}
  #|  if (event.isTrusted) {
  #|    document[Symbol.for('ourdocs.clipboard.pending-write')]?.abort();
  #|    if (data.images.length) write(exported).catch(() => {});
  #|  }
  #|  return true;
  #|}

///|
extern "js" fn clipboard_write(exported : String) -> ClipboardWrite =
  #|async exported => {
  #|  const data = JSON.parse(exported);
  #|  if (!data.accepted || !navigator.clipboard?.write || typeof ClipboardItem === 'undefined') return false;
  #|  const pending = Symbol.for('ourdocs.clipboard.pending-write');
  #|  document[pending]?.abort();
  #|  const controller = new AbortController();
  #|  document[pending] = controller;
  #|  const token = data.images.length && data.internal ? crypto.randomUUID() : '';
  #|  const html = async () => {
  #|    if (!data.images.length) return data.html;
  #|    const template = document.createElement('template');
  #|    template.innerHTML = data.html;
  #|    if (token) {
  #|      // ClipboardEvent does not expose Async Clipboard web custom formats.
  #|      // Match the HTML to this page's last image copy for native paste.
  #|      template.content.firstElementChild.dataset.ourdocsImageCopy = token;
  #|    }
  #|    const slots = [...template.content.querySelectorAll('[data-ourdocs-image-slot]')];
  #|    const sources = new Map();
  #|    // Bound the combined inline HTML, including repeated uses of a single image.
  #|    let remaining = 32 * 1024 * 1024 - data.html.length;
  #|    const signal = AbortSignal.any([controller.signal, AbortSignal.timeout(5000)]);
  #|    for (const slot of slots) {
  #|      const index = Number(slot.dataset.ourdocsImageSlot);
  #|      slot.removeAttribute('data-ourdocs-image-slot');
  #|      if (signal.aborted || remaining <= 0) continue;
  #|      if (!sources.has(index)) {
  #|        const request = data.images[index];
  #|        let source = '';
  #|        try {
  #|          const response = await fetch(request.path, {
  #|            mode: 'same-origin', credentials: 'same-origin', redirect: 'error',
  #|            headers: { 'X-Ourdocs-User': request.owner }, signal,
  #|          });
  #|          const length = Number(response.headers.get('Content-Length'));
  #|          if (response.ok && response.headers.get('Content-Type') === 'image/png' &&
  #|              length > 0 && Math.ceil(length / 3) * 4 + 128 <= remaining) {
  #|            const blob = await response.blob();
  #|            source = await new Promise((resolve, reject) => {
  #|              const reader = new FileReader();
  #|              reader.onload = () => resolve(reader.result);
  #|              reader.onerror = () => reject(reader.error);
  #|              reader.readAsDataURL(blob);
  #|            });
  #|          } else {
  #|            await response.body?.cancel();
  #|          }
  #|        } catch {}
  #|        sources.set(index, source);
  #|      }
  #|      const source = sources.get(index);
  #|      if (!source || source.length + slot.innerHTML.length + 32 > remaining) continue;
  #|      remaining -= source.length + slot.innerHTML.length + 32;
  #|      const image = document.createElement('img');
  #|      image.alt = slot.textContent;
  #|      image.src = source;
  #|      slot.replaceChildren(image);
  #|    }
  #|    controller.signal.throwIfAborted();
  #|    return template.innerHTML;
  #|  };
  #|  const custom = 'web application/x-ourdocs-fragment+json';
  #|  const types = {
  #|    'text/html': html().then(value => new Blob([value], { type: 'text/html' })),
  #|    'text/plain': new Blob([data.text], { type: 'text/plain' }),
  #|  };
  #|  if (ClipboardItem.supports?.(custom) && data.internal) {
  #|    types[custom] = new Blob([data.internal], { type: custom });
  #|  }
  #|  try {
  #|    await navigator.clipboard.write([new ClipboardItem(types)]);
  #|    if (token && !controller.signal.aborted) {
  #|      document[Symbol.for('ourdocs.clipboard.image-copy')] = { token, internal: data.internal };
  #|    }
  #|    return true;
  #|  } finally {
  #|    if (document[pending] === controller) delete document[pending];
  #|  }
  #|}

///|
pub extern "js" fn clipboard_event_fragment(event : ClipboardEvent) -> String =
  #|event => {
  #|  const data = event.clipboardData;
  #|  const internal = data.getData('application/x-ourdocs-fragment+json') ||
  #|    data.getData('web application/x-ourdocs-fragment+json');
  #|  if (internal) return internal;
  #|  const copy = document[Symbol.for('ourdocs.clipboard.image-copy')];
  #|  if (!copy) return '';
  #|  const html = data.getData('text/html');
  #|  return html.includes('data-ourdocs-image-copy="' + copy.token + '"') ? copy.internal : '';
  #|}

///|
/// Browser API access only; fragment interpretation stays in MoonBit.
extern "js" fn clipboard_exchange(
  action : String,
  exported : String,
  write : (String) -> ClipboardWrite,
  callback : (String, FixedArray[ImageFile]) -> Unit,
) -> Unit =
  #|(action,exported,write,callback)=>{
  #| const limit=1048576,internal='web application/x-ourdocs-fragment+json';
  #| const finish=(ok,data={},files=[])=>callback(JSON.stringify({ok,internal:'',html:'',text:'',...data}),files);
  #| (async()=>{
  #|   if(action==='copy'||action==='cut'){
  #|     finish(await write(exported));return;
  #|   }
  #|   if(action!=='paste'||!navigator.clipboard?.read){finish(false);return;}
  #|   const items=await navigator.clipboard.read();const data={};
  #|   for(const item of items){for(const [type,key] of [[internal,'internal'],['text/html','html'],['text/plain','text']]){
  #|     const readLimit = key === 'html' ? 32 * 1024 * 1024 : limit;
  #|     if(data[key]||!item.types.includes(type))continue;const blob=await item.getType(type);if(blob.size>readLimit*4)continue;
  #|     const value=await blob.text();if(value.length<=readLimit)data[key]=value;
  #|   }}
  #|   const files=[];
  #|   if(!data.internal)for(const item of items){const type=item.types.find(type=>type.startsWith('image/'));if(type){const blob=await item.getType(type);files.push(new File([blob],'clipboard.'+(type.split('/')[1]||'png'),{type}));}}
  #|   finish(true,data,files);
  #| })().catch(()=>finish(false));
  #|}
