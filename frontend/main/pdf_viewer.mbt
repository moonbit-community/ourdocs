///|
/// Scope the worker, fetch, and PDF.js scroll observers to the open dialog.
extern "js" fn mount_pdf_viewer(
  id : String,
  path : String,
  owner : String,
  report : (Int32, Int32, Int32, Int32) -> Unit,
) -> Unit =
  #|(id, path, owner, report) => {
  #|  const dialog = document.getElementById(id);
  #|  const container = dialog?.querySelector('[data-pdf-scroll]');
  #|  if (!dialog?.open || !container) return;
  #|  const sessions = document[Symbol.for('ourdocs.pdf-viewers')] ??= new Map();
  #|  sessions.get(id)?.stop();
  #|  const abort = new AbortController();
  #|  const {signal} = abort;
  #|  let task, viewer, resize, ready = false;
  #|  const session = {
  #|    stop() {
  #|      if (signal.aborted) return;
  #|      sessions.delete(id);
  #|      abort.abort();
  #|      resize?.disconnect();
  #|      viewer?.setDocument(null);
  #|      task?.destroy().catch(() => {});
  #|    },
  #|    control(action) {
  #|      if (!ready) return;
  #|      switch (action) {
  #|        case 'previous': viewer.previousPage(); break;
  #|        case 'next': viewer.nextPage(); break;
  #|        case 'fit': viewer.currentScaleValue = 'page-width'; break;
  #|        case 'zoom-in': viewer.currentScale = Math.min(4, viewer.currentScale * 1.2); break;
  #|        case 'zoom-out': viewer.currentScale = Math.max(0.1, viewer.currentScale / 1.2); break;
  #|      }
  #|    },
  #|  };
  #|  const fail = status => {
  #|    if (signal.aborted) return;
  #|    session.stop();
  #|    report(status, 0, 0, 0);
  #|  };
  #|  const update = () => {
  #|    if (!signal.aborted && ready) report(200, viewer.currentPageNumber, viewer.pagesCount, Math.round(viewer.currentScale * 100));
  #|  };
  #|  sessions.set(id, session);
  #|  dialog.addEventListener('close', () => session.stop(), {once: true, signal});
  #|  (async () => {
  #|    const build = document.querySelector('meta[name="ourdocs-build"]')?.content;
  #|    if (!/^[a-f0-9]{64}$/.test(build ?? '')) { fail(0); return; }
  #|    const assets = new URL(`/shell/${build}/pdf/`, location.origin);
  #|    const asset = name => new URL(name, assets).href;
  #|    const stylesheet = document.querySelector(`link[href="${asset('pdf_viewer.css')}"]`) || document.createElement('link');
  #|    const styled = stylesheet.sheet ? Promise.resolve(true) : new Promise(resolve => {
  #|      stylesheet.addEventListener('load', () => resolve(true), {once: true});
  #|      stylesheet.addEventListener('error', () => { stylesheet.remove(); resolve(false); }, {once: true});
  #|      if (!stylesheet.isConnected) {
  #|        stylesheet.rel = 'stylesheet';
  #|        stylesheet.href = asset('pdf_viewer.css');
  #|        document.head.append(stylesheet);
  #|      }
  #|    });
  #|    const response = await fetch(path, {
  #|      credentials: 'same-origin', headers: {'X-Ourdocs-User': owner},
  #|      signal: AbortSignal.any([signal, AbortSignal.timeout(35000)]),
  #|    });
  #|    if (!response.ok) { fail(response.status); return; }
  #|    if (Number(response.headers.get('Content-Length')) > 32 * 1024 * 1024) { response.body?.cancel().catch(() => {}); fail(413); return; }
  #|    const pdf = await response.arrayBuffer();
  #|    if (pdf.byteLength > 32 * 1024 * 1024) { fail(413); return; }
  #|    const data = new Uint8Array(pdf);
  #|    if (!new TextDecoder().decode(data.subarray(0, 1024)).includes('%PDF-')) { fail(422); return; }
  #|    const pdfjs = await import(asset('pdf.mjs'));
  #|    const [{PDFViewer, EventBus}, cssReady] = await Promise.all([import(asset('pdf_viewer.mjs')), styled]);
  #|    if (signal.aborted) return;
  #|    if (!cssReady) { fail(0); return; }
  #|    pdfjs.GlobalWorkerOptions.workerSrc = asset('pdf.worker.mjs');
  #|    const eventBus = new EventBus();
  #|    viewer = new PDFViewer({
  #|      container, eventBus, abortSignal: signal,
  #|      annotationMode: pdfjs.AnnotationMode.DISABLE,
  #|      enablePermissions: true,
  #|      enableAutoLinking: false,
  #|      maxCanvasPixels: 16 * 1024 * 1024,
  #|      maxCanvasDim: 8192,
  #|    });
  #|    eventBus.on('pagesinit', () => {
  #|      viewer.currentScaleValue = 'page-width';
  #|      ready = true;
  #|      update();
  #|    }, {signal});
  #|    for (const type of ['pagechanging', 'scalechanging']) eventBus.on(type, update, {signal});
  #|    eventBus.on('pagerendered', ({error}) => { if (error) fail(422); }, {signal});
  #|    let width = container.clientWidth;
  #|    resize = new ResizeObserver(() => {
  #|      const next = container.clientWidth;
  #|      if (ready && next > 0 && next !== width && viewer.currentScaleValue === 'page-width') viewer.currentScaleValue = 'page-width';
  #|      width = next;
  #|    });
  #|    resize.observe(container);
  #|    task = pdfjs.getDocument({
  #|      data, cMapUrl: asset('cmaps/'), cMapPacked: true,
  #|      standardFontDataUrl: asset('standard_fonts/'), wasmUrl: asset('wasm/'), iccUrl: asset('iccs/'),
  #|      disableAutoFetch: true, enableXfa: false,
  #|      maxImageSize: 32 * 1024 * 1024, canvasMaxAreaInBytes: 64 * 1024 * 1024,
  #|    });
  #|    task.onPassword = () => fail(423);
  #|    const pdfDocument = await task.promise;
  #|    if (signal.aborted) return;
  #|    await pdfDocument.getPage(1);
  #|    if (!signal.aborted) viewer.setDocument(pdfDocument);
  #|  })().catch(error => fail(error?.name === 'InvalidPDFException' ? 422 : 0));
  #|}

///|
extern "js" fn control_pdf_viewer(id : String, action : String) -> Unit =
  #|(id, action) => document[Symbol.for('ourdocs.pdf-viewers')]?.get(id)?.control(action)

///|
extern "js" fn stop_pdf_viewer(id : String) -> Unit =
  #|id => document[Symbol.for('ourdocs.pdf-viewers')]?.get(id)?.stop()
