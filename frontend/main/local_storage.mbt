///|
#derive(Eq, @json.FromJson, @json.ToJson)
struct LocalRecord {
  key : String
  value : String
}

///|
#derive(@json.FromJson)
struct LocalResult {
  ok : Bool
  value : String
  records : Array[LocalRecord]
}

///|
/// IndexedDB interop owns transactions only; callers own record semantics.
extern "js" fn local_transaction(
  operation : String,
  key : String,
  value : String,
) -> @js.Promise[String] =
  #|(operation, key, value) => {
  #| const name = Symbol.for('ourdocs.local-store.v1');
  #| const store = globalThis[name] ||= {};
  #| const open = () => store.db ||= new Promise((resolve, reject) => {
  #|   const request = indexedDB.open('ourdocs-local-v1', 1);
  #|   request.onupgradeneeded = () => request.result.createObjectStore('records');
  #|   request.onerror = () => { store.db = null; reject(request.error); };
  #|   request.onblocked = () => { store.db = null; reject(new Error('blocked')); };
  #|   request.onsuccess = () => {
  #|     const db = request.result;
  #|     db.onversionchange = () => { db.close(); store.db = null; };
  #|     resolve(db);
  #|   };
  #| });
  #| return Promise.resolve().then(open).then(db => new Promise((resolve, reject) => {
  #|   let transaction;
  #|   const mode = operation === 'get' || operation === 'list' ? 'readonly' : 'readwrite';
  #|   try { transaction = db.transaction('records', mode, {durability:'strict'}); }
  #|   catch { transaction = db.transaction('records', mode); }
  #|   const records = transaction.objectStore('records'), result = {ok:true, value:'', records:[]};
  #|   transaction.oncomplete = () => resolve(JSON.stringify(result));
  #|   transaction.onabort = transaction.onerror = () => reject(transaction.error);
  #|   if (operation === 'put') records.put(value, key);
  #|   else if (operation === 'put-records') {
  #|     try {
  #|       for (const record of JSON.parse(value)) records.put(record.value, record.key);
  #|     } catch { transaction.abort(); }
  #|   }
  #|   else if (operation === 'acknowledge') {
  #|     const payload = JSON.parse(value);
  #|     const current = records.get(key);
  #|     current.onsuccess = () => {
  #|       if ((current.result || '') !== payload.expected) { result.ok = false; return; }
  #|       try {
  #|         records.put(payload.baseline, key);
  #|         for (const record of payload.records) {
  #|           const request = records.get(record.key);
  #|           request.onsuccess = () => { if (request.result === record.value) records.delete(record.key); };
  #|         }
  #|       } catch { transaction.abort(); }
  #|     };
  #|   }
  #|   else if (operation === 'remove') records.delete(key);
  #|   else if (operation === 'compare-remove') {
  #|     const request = records.get(key);
  #|     request.onsuccess = () => { if (request.result === value) records.delete(key); };
  #|   } else if (operation === 'get') {
  #|     const request = records.get(key);
  #|     request.onsuccess = () => { result.value = typeof request.result === 'string' ? request.result : ''; };
  #|   } else if (operation === 'list') {
  #|     const request = records.openCursor(IDBKeyRange.bound(key, key + '\uffff'));
  #|     request.onsuccess = () => { const cursor = request.result; if (!cursor) return; if (typeof cursor.value === 'string') result.records.push({key:cursor.key,value:cursor.value}); cursor.continue(); };
  #|   } else transaction.abort();
  #| })).catch(() => JSON.stringify({ok:false, value:'', records:[]}));
  #|}

///|
extern "js" fn local_completion(
  promise : @js.Promise[String],
  done : (String) -> Unit,
) -> Unit =
  #|(promise, done) => { promise.then(done); }

///|
extern "js" fn after_transaction(done : () -> Unit) -> Unit =
  #|(done) => queueMicrotask(done)

///|
fn local_write(
  operation : String,
  key : String,
  value : String,
  done : (Bool) -> Unit,
) -> Unit {
  local_completion(local_transaction(operation, key, value), raw => {
    let ok = try {
      let result : LocalResult = @json.from_json(@json.parse(raw))
      result.ok
    } catch {
      _ => false
    }
    done(ok)
  })
}

///|
fn local_prefix(kind : String, user : String, document : String) -> String {
  "\{kind}:\{encoded(user)}:\{encoded(document)}:"
}

///|
fn cache_key(user : String, path : String) -> String {
  "cache:\{encoded(user)}:\{encoded(path)}"
}

///|
/// This marker enables local recovery, never authorizes an API request.
extern "js" fn remember_local_user(raw : String) -> Unit =
  #|(raw) => { const value = JSON.stringify({user:JSON.parse(raw),expires:Date.now()+604800000}); globalThis[Symbol.for('ourdocs.local-account.v1')] = value; try { localStorage.setItem('ourdocs.local-account.v1', value); } catch {} }

///|
extern "js" fn local_user_json() -> String =
  #|() => { let raw; try { raw = localStorage.getItem('ourdocs.local-account.v1'); } catch { raw = globalThis[Symbol.for('ourdocs.local-account.v1')]; } try { const saved = JSON.parse(raw); return saved?.expires > Date.now() ? JSON.stringify(saved.user) : ''; } catch { return ''; } }

///|
extern "js" fn local_user_id() -> String =
  #|() => { let raw; try { raw = localStorage.getItem('ourdocs.local-account.v1'); } catch { raw = globalThis[Symbol.for('ourdocs.local-account.v1')]; } try { const saved = JSON.parse(raw); return saved?.expires > Date.now() ? saved.user.id : ''; } catch { return ''; } }

///|
extern "js" fn forget_local_user() -> Unit =
  #|() => { delete globalThis[Symbol.for('ourdocs.local-account.v1')]; try { localStorage.removeItem('ourdocs.local-account.v1');localStorage.removeItem('ourdocs.active-preferences'); } catch {} }

///|
extern "js" fn last_opened_space(owner : String) -> String =
  #|owner => {
  #|  try { return localStorage.getItem('ourdocs.last-space.v1:' + owner) ?? ''; }
  #|  catch { return ''; }
  #|}

///|
extern "js" fn remember_opened_space(owner : String, space : String) -> Unit =
  #|(owner, space) => {
  #|  try { localStorage.setItem('ourdocs.last-space.v1:' + owner, space); }
  #|  catch {}
  #|}

///|
fn cached_user() -> User? {
  Some(@json.from_json(@json.parse(local_user_json()))) catch {
    _ => None
  }
}

///|
async fn cached_response(path : String, owner : String) -> Response noraise {
  let response : Response = @json.from_json(
    @json.parse(fetch_response(path, "GET", "", owner).wait()),
  ) catch {
    _ => { status: 0, data: Json::null(), }
  }
  if response.status == 200 {
    if path.has_prefix("/api/documents/") {
      ignore(commit_baseline(owner, path, response.data.stringify(), []))
    } else {
      ignore(
        local_transaction(
          "put",
          cache_key(owner, path),
          response.data.stringify(),
        ).wait(),
      ) catch {
        _ => ()
      }
    }
  } else if response.status == 0 && local_user_id() == owner {
    try {
      let stored : LocalResult = @json.from_json(
        @json.parse(local_transaction("get", cache_key(owner, path), "").wait()),
      )
      if stored.ok && !stored.value.is_empty() {
        if path.has_prefix("/api/documents/") {
          let data : DocumentData = @json.from_json(@json.parse(stored.value))
          if data.shared_only() {
            return response
          }
          let metadata : LocalResult = @json.from_json(
            @json.parse(
              local_transaction(
                "get",
                cache_key(
                  owner,
                  "/api/document-metadata/" + encoded(data.document.id),
                ),
                "",
              ).wait(),
            ),
          )
          if metadata.ok && !metadata.value.is_empty() {
            let document : Document = @json.from_json(
              @json.parse(metadata.value),
            )
            if document.title_revision > data.document.title_revision {
              let payload = {
                "document": @json.ToJson::to_json(document),
                "content": @json.ToJson::to_json(data.content),
                "image_dimensions": @json.ToJson::to_json(
                  data.image_dimensions.unwrap_or(Map([])),
                ),
              }
              if data.access is Some(access) {
                payload["access"] = @json.to_json(access)
              }
              if data.contributors is Some(contributors) {
                payload["contributors"] = @json.to_json(contributors)
              }
              return { status: 299, data: Json::object(payload), }
            }
          }
        }
        return { status: 299, data: @json.parse(stored.value), }
      }
    } catch {
      _ => ()
    }
  }
  response
}

///|
fn cached_request(
  path : String,
  owner : String,
  emit : @rabbita.Emit[Response],
) -> @rabbita.Cmd {
  @rabbita.perform(response => emit(response), () => {
    cached_response(path, owner)
  })
}

///|
fn cache_space_documents(
  owner : String,
  path : String,
  data : Json,
) -> @rabbita.Cmd {
  @rabbita.perform(_ => @rabbita.none, () => {
    try {
      let key = cache_key(owner, path)
      if data is Null {
        local_transaction("remove", key, "").wait() |> ignore
      } else {
        local_transaction("put", key, data.stringify()).wait() |> ignore
      }
    } catch {
      _ => ()
    }
  })
}

///|
fn persist_user(user : User) -> Unit {
  remember_local_user(@json.ToJson::to_json(user).stringify())
}

///|
/// Cached bodies advance with the server revision; title metadata has its own
/// revision. Compare-and-swap prevents an older tab/GET from downgrading either.
fn merged_baseline(previous : String, incoming : String) -> String {
  try {
    let old : DocumentData = @json.from_json(@json.parse(previous))
    let next : DocumentData = @json.from_json(@json.parse(incoming))
    let document = if old.document.title_revision > next.document.title_revision {
      old.document
    } else {
      next.document
    }
    let content = if old.content.revision > next.content.revision {
      old.content
    } else {
      next.content
    }
    let dimensions = old.image_dimensions.unwrap_or(Map([])).copy()
    for id, size in next.image_dimensions.unwrap_or(Map([])) {
      dimensions[id] = size
    }
    let payload = {
      "document": @json.ToJson::to_json(document),
      "content": @json.ToJson::to_json(content),
      "image_dimensions": @json.ToJson::to_json(dimensions),
    }
    let access = if next.access is Some(_) { next.access } else { old.access }
    if access is Some(access) {
      payload["access"] = @json.to_json(access)
    }
    let contributors = match (old.contributors, next.contributors) {
      (Some(old), Some(next)) =>
        Some(if old.version > next.version { old } else { next })
      (None, next) => next
      (old, None) => old
    }
    if contributors is Some(contributors) {
      payload["contributors"] = @json.to_json(contributors)
    }
    Json::object(payload).stringify()
  } catch {
    _ => incoming
  }
}

///|
async fn commit_baseline(
  owner : String,
  path : String,
  incoming : String,
  records : Array[LocalRecord],
) -> Bool noraise {
  try {
    for _ in 0..<8 {
      let current : LocalResult = @json.from_json(
        @json.parse(local_transaction("get", cache_key(owner, path), "").wait()),
      )
      if !current.ok {
        return false
      }
      let payload = Json::object({
        "expected": Json::string(current.value),
        "baseline": Json::string(merged_baseline(current.value, incoming)),
        "records": @json.ToJson::to_json(records),
      }).stringify()
      let result : LocalResult = @json.from_json(
        @json.parse(
          local_transaction("acknowledge", cache_key(owner, path), payload).wait(),
        ),
      )
      if result.ok {
        return true
      }
    }
    false
  } catch {
    _ => false
  }
}

///|
fn refresh_baseline(
  owner : String,
  path : String,
  revision : Int32,
  records : Array[LocalRecord],
  done : (Bool) -> Unit,
) -> Unit {
  local_completion(
    @js.Promise::from_async(() => {
      try {
        let response : Response = @json.from_json(
          @json.parse(fetch_response(path, "GET", "", owner).wait()),
        )
        guard response.status == 200 else { return "false" }
        let baseline : DocumentData = @json.from_json(response.data)
        guard baseline.content.revision >= revision else { return "false" }
        if commit_baseline(owner, path, response.data.stringify(), records) {
          "true"
        } else {
          "false"
        }
      } catch {
        _ => "false"
      }
    }),
    raw => done(raw == "true"),
  )
}

///|
extern "js" fn load_document_panel(owner : String) -> String =
  #|owner => {
  #|  try { return localStorage.getItem('ourdocs.document-panel.v1:' + owner) ?? ''; }
  #|  catch { return ''; }
  #|}

///|
extern "js" fn store_document_panel(owner : String, value : String) -> Unit =
  #|(owner, value) => {
  #|  try {
  #|    const key = 'ourdocs.document-panel.v1:' + owner;
  #|    if (value) localStorage.setItem(key, value);
  #|    else localStorage.removeItem(key);
  #|  } catch {}
  #|}
