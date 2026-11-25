///|
suberror ForegroundRefresh {
  ForegroundRefresh(Int32, Bool, @rabbita.Emit[Bool])
}

///|
extern "js" fn watch_foreground_refresh(
  interval_ms : Int32,
  watch_account : Bool,
  refresh : (Bool) -> Unit,
) -> () -> Unit =
  #|(interval, watchAccount, refresh) => {
  #|  const abort = new AbortController();
  #|  const options = { signal: abort.signal };
  #|  const active = () => !document.hidden && navigator.onLine;
  #|  let timer;
  #|  const schedule = (delay) => {
  #|    clearTimeout(timer);
  #|    if (active()) timer = setTimeout(() => {
  #|      if (active()) refresh(false);
  #|      schedule(interval);
  #|    }, delay);
  #|  };
  #|  const wake = () => schedule(100);
  #|  document.addEventListener('visibilitychange', wake, options);
  #|  addEventListener('focus', wake, options);
  #|  addEventListener('online', wake, options);
  #|  addEventListener('offline', wake, options);
  #|  addEventListener('pageshow', event => { if (event.persisted) wake(); }, options);
  #|  if (watchAccount) {
  #|    const account = raw => {
  #|      try { return JSON.parse(raw)?.user?.id; } catch { return undefined; }
  #|    };
  #|    addEventListener('storage', event => {
  #|      if (!navigator.onLine || event.storageArea !== localStorage) return;
  #|      if (event.key === null || (event.key === 'ourdocs.local-account.v1' && account(event.oldValue) !== account(event.newValue))) {
  #|        refresh(true);
  #|        schedule(interval);
  #|      }
  #|    }, options);
  #|  }
  #|  schedule(interval);
  #|  return () => { abort.abort(); clearTimeout(timer); };
  #|}

///|
fn load_foreground_refresh(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is ForegroundRefresh(interval, watch_account, emit) else {
    return None
  }
  let mut emit = emit
  let stop = watch_foreground_refresh(interval, watch_account, changed => {
    scheduler.add(emit(changed))
  })
  Some({
    unload: _ => stop(),
    update_tagger: value => {
      if value is ForegroundRefresh(_, _, next) {
        emit = next
      }
    },
  })
}

///|
fn foreground_refresh(
  key : String,
  interval_ms : Int32,
  emit : @rabbita.Emit[Bool],
  watch_account~ : Bool = false,
) -> @sub.Sub {
  @sub.custom_sub(
    key,
    Local,
    ForegroundRefresh(interval_ms, watch_account, emit),
    @sub.SubLoader(load_foreground_refresh),
  )
}
