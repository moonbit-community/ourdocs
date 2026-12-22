///|
extern "js" fn mount_office_viewer(
  id : String,
  path : String,
  owner : String,
  filename : String,
  language : String,
  report : (Int32) -> Unit,
  close : () -> Unit,
) -> Unit =
  #|(id, path, owner, filename, language, report, close) => {
  #|  const dialog = document.getElementById(id);
  #|  const stage = dialog?.querySelector('[data-office-stage]');
  #|  if (!dialog?.open || !stage) return;
  #|  dialog.stopOfficeViewer?.();
  #|  const build = document.querySelector('meta[name="ourdocs-build"]')?.content;
  #|  if (!/^[a-f0-9]{64}$/.test(build ?? '')) { report(0); return; }
  #|  const abort = new AbortController(), {signal} = abort;
  #|  const frame = document.createElement('iframe');
  #|  frame.className = 'attachment-office-frame';
  #|  frame.title = filename;
  #|  frame.setAttribute('sandbox', 'allow-scripts');
  #|  frame.setAttribute('referrerpolicy', 'no-referrer');
  #|  const stop = () => {
  #|    abort.abort();
  #|    clearTimeout(timer);
  #|    frame.remove();
  #|    delete dialog.stopOfficeViewer;
  #|  };
  #|  const fail = status => { if (!signal.aborted) { stop(); report(status); } };
  #|  const timer = setTimeout(() => fail(408), 45000);
  #|  dialog.stopOfficeViewer = stop;
  #|  dialog.addEventListener('close', stop, {once: true, signal});
  #|  let ready = false, sent = false, bytes;
  #|  const send = () => {
  #|    if (!ready || !bytes || signal.aborted) return;
  #|    const name = /\.(doc|xls|ppt)$/i.test(filename) ? filename + 'x' : filename;
  #|    frame.contentWindow.postMessage({type:'ourdocs-office-document', name, bytes}, '*', [bytes]);
  #|    sent = true;
  #|    bytes = undefined;
  #|  };
  #|  window.addEventListener('message', event => {
  #|    if (event.source !== frame.contentWindow || event.origin !== 'null') return;
  #|    if (event.data?.type === 'ourdocs-office-close') { close(); return; }
  #|    if (event.data?.type !== 'ourdocs-office-status') return;
  #|    if (event.data.status === 100 && !sent) { ready = true; send(); }
  #|    if (event.data.status === 422) fail(422);
  #|    if (event.data.status === 200) { clearTimeout(timer); report(200); }
  #|  }, {signal});
  #|  frame.src = `/shell/${build}/office/index.html?lang=${encodeURIComponent(language)}`;
  #|  stage.append(frame);
  #|  (async () => {
  #|    const response = await fetch(path, {credentials:'same-origin', headers:{'X-Ourdocs-User':owner}, signal});
  #|    if (!response.ok) { fail(response.status); return; }
  #|    bytes = await response.arrayBuffer();
  #|    send();
  #|  })().catch(() => fail(0));
  #|}

///|
extern "js" fn stop_office_viewer(id : String) -> Unit =
  #|id => document.getElementById(id)?.stopOfficeViewer?.()
