///|
/// Toolbar clipboard actions reuse the same fragment codec as native events.
fn clipboard_command(
  id : String,
  session : @collab.Session,
  action : String,
  done : @rabbita.Emit[Bool],
  receive_images : (Array[ImageFile]) -> @rabbita.Cmd?,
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
        session, "{\"kind\":\"copy\",\"internal\":\"\",\"html\":\"\",\"text\":\"\",\"plain\":false}",
      )
    }
    let exported : ClipboardReply? = Some(@json.from_json(@json.parse(request))) catch {
      _ => None
    }
    if action != "paste" && (exported is None || !exported.unwrap().accepted) {
      scheduler.add(done(false))
      return
    }
    clipboard_exchange(action, request, (raw, files) => {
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
      if action == "paste" && files.length() > 0 {
        session.dispatch(Select(left, right))
        if receive_images(files.iter().to_array()) is Some(command) {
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
          _ => { accepted: false, internal: "", html: "", text: "", }
        }
        if !reply.accepted {
          session.dispatch(
            Select(
              doc.offset_of(previous.anchor),
              doc.offset_of(previous.focus),
            ),
          )
        }
        sync_bridge(id, wire(session.view()))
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
) -> @rabbita.Cmd {
  @cmd.custom_cmd(scheduler => {
    clipboard_exchange("copy", encode_clipboard_fragment(fragment), (raw, _) => {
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
  @cmd.custom_cmd(scheduler => {
    clipboard_exchange("paste", "", (raw, _) => {
      let result : ClipboardExchange? = Some(@json.from_json(@json.parse(raw))) catch {
        _ => None
      }
      let fragment = result.bind(value => {
        if value.ok {
          decode_clipboard_fragment(value.internal, value.html)
        } else {
          None
        }
      })
      scheduler.add(done(fragment))
    })
  })
}

///|
extern "js" fn clipboard_connected(id : String) -> Bool =
  #|id=>!!document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.element?.isConnected

///|
/// Browser API access only; fragment interpretation stays in MoonBit.
extern "js" fn clipboard_exchange(
  action : String,
  exported : String,
  callback : (String, FixedArray[ImageFile]) -> Unit,
) -> Unit =
  #|(action,exported,callback)=>{
  #| const limit=1048576,internal='web application/x-ourdocs-fragment+json';
  #| const finish=(ok,data={},files=[])=>callback(JSON.stringify({ok,internal:'',html:'',text:'',...data}),files);
  #| (async()=>{
  #|   if(action==='copy'||action==='cut'){
  #|     const data=JSON.parse(exported);
  #|     if(!data.accepted||!navigator.clipboard?.write||typeof ClipboardItem==='undefined'){finish(false);return;}
  #|     const types={'text/plain':new Blob([data.text],{type:'text/plain'}),'text/html':new Blob([data.html],{type:'text/html'})};
  #|     if(ClipboardItem.supports?.(internal)&&data.internal)types[internal]=new Blob([data.internal],{type:internal});
  #|     await navigator.clipboard.write([new ClipboardItem(types)]);finish(true);return;
  #|   }
  #|   if(action!=='paste'||!navigator.clipboard?.read){finish(false);return;}
  #|   const items=await navigator.clipboard.read();const data={};
  #|   for(const item of items){for(const [type,key] of [[internal,'internal'],['text/html','html'],['text/plain','text']]){
  #|     if(data[key]||!item.types.includes(type))continue;const blob=await item.getType(type);if(blob.size>limit*4)continue;
  #|     const value=await blob.text();if(value.length<=limit)data[key]=value;
  #|   }}
  #|   const files=[];
  #|   if(!data.internal)for(const item of items){const type=item.types.find(type=>type.startsWith('image/'));if(type){const blob=await item.getType(type);files.push(new File([blob],'clipboard.'+(type.split('/')[1]||'png'),{type}));}}
  #|   finish(true,data,files);
  #| })().catch(()=>finish(false));
  #|}
