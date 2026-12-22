///|
pub(all) struct MermaidLayoutPicker {
  id : String
  label : String
  value : String
  options : Array[(String, String)]
  disabled : Bool
  change : @rabbita.Emit[String]
}

///|
#derive(Eq)
pub(all) struct MermaidLabels {
  layout : String
  source : String
  split : String
  preview : String
  loading : String
  invalid : String
  unavailable : String
  edit : String
  image : String
  view_controls : String
  zoom_in : String
  zoom_out : String
  reset_view : String
}

///|
#derive(Eq)
priv struct MermaidLayout {
  modes : Map[String, String]
  sizes : Map[String, (Int32, Int32)]
  labels : MermaidLabels
}

///|
fn native_mermaid_picker(picker : MermaidLayoutPicker) -> @html.Html {
  @html.select(
    id=picker.id,
    disabled=picker.disabled,
    attrs=@html.Attrs::build().aria_label(picker.label),
    on_change=picker.change,
    picker.options.map(pair => {
      @html.option(value=pair.0, selected=pair.0 == picker.value, pair.1)
    }),
  )
}

///|
fn mermaid_view_control(
  action : String,
  label : String,
  path : String,
) -> @html.Html {
  @html.button(
    type_="button",
    attrs=@html.Attrs::build()
      .data_set("mermaid-view-action", action)
      .data_set("tooltip", label)
      .aria_label(label),
    @html.span(
      attrs=@html.Attrs::build().aria_hidden("true"),
      @svg.svg(
        view_box="0 0 24 24",
        width=16,
        height=16,
        attrs=@svg.Attrs::build()
          .fill("none")
          .stroke("currentColor")
          .stroke_width("1.7")
          .stroke_linecap("round")
          .stroke_linejoin("round"),
        [@svg.path(d=path)],
      ),
    ),
  )
}

///|
fn mermaid_preview_panel(
  labels : MermaidLabels,
  size : (Int32, Int32)?,
  edit : @rabbita.Cmd,
  read_only : Bool,
) -> @html.Html {
  let attrs = @html.Attrs::build()
    .contenteditable("false")
    .data_set("mermaid-preview", "")
    .data_set("mermaid-image-label", labels.image)
  let attrs = if size is Some((width, height)) {
    attrs
    .style("--mermaid-saved-width", "\{width}px")
    .style("--mermaid-saved-ratio", "\{width} / \{height}")
    .data_set("mermaid-size", "")
  } else {
    attrs
  }
  @html.div(class="blocks-mermaid-preview", attrs~, [
    @html.div(
      class="blocks-mermaid-image",
      attrs=@html.Attrs::build().data_set("mermaid-image", ""),
      @html.nothing,
    ),
    @html.div(
      class="blocks-mermaid-view-controls",
      attrs=@html.Attrs::build().role("group").aria_label(labels.view_controls),
      [
        mermaid_view_control("out", labels.zoom_out, "M5 12h14"),
        @html.span(
          attrs=@html.Attrs::build().data_set("mermaid-zoom", ""),
          "100%",
        ),
        mermaid_view_control("in", labels.zoom_in, "M5 12h14 M12 5v14"),
        mermaid_view_control(
          "reset",
          labels.reset_view,
          "M4 11a8 8 0 1 1 2.5 7 M4 5v6h6 M12 12h.01",
        ),
      ],
    ),
    @html.div(class="blocks-mermaid-feedback", [
      @html.div(attrs=@html.Attrs::build().role("status"), [
        @html.span(class="blocks-mermaid-loading", labels.loading),
        @html.span(class="blocks-mermaid-invalid", labels.invalid),
        @html.span(class="blocks-mermaid-unavailable", labels.unavailable),
      ]),
      @html.button(
        type_="button",
        class="blocks-mermaid-edit",
        on_click=edit,
        if read_only {
          labels.source
        } else {
          labels.edit
        },
      ),
    ]),
  ])
}

///|
extern "js" fn focus_mermaid_layout(owner : String, block : String) -> Unit =
  #|(owner, block) => document.getElementById(`${owner}-mermaid-layout-${block}`)?.focus({ preventScroll: true })

///|
// Render on demand in an opaque-origin iframe. Only the private port carries
// results, and the editor decodes each generated SVG as a static image.
extern "js" fn bind_mermaid_previews(
  root : MermaidRoot,
  size_ready : (String, String, Int32, Int32) -> Bool,
) -> () -> Unit =
  #|(root, sizeReady) => {
  #|  const runtimeKey = Symbol.for('ourdocs.mermaid.renderer');
  #|  const runtime = document[runtimeKey] ??= (() => {
  #|    const build = document.querySelector('meta[name="ourdocs-build"]')?.content;
  #|    const prefix = /^[a-f0-9]{64}$/.test(build || '') ? '/shell/' + build : '';
  #|    const url = prefix + '/mermaid/render.js';
  #|    let frame, port, frameReady, bundle, request = 0;
  #|    let queue = Promise.resolve();
  #|    function disposeFrame() {
  #|      port?.close(); frame?.remove();
  #|      port = frame = frameReady = undefined;
  #|    }
  #|    async function connect() {
  #|      if (frameReady) return frameReady;
  #|      bundle ??= fetch(url, { signal: AbortSignal.timeout(15000) }).then(response => {
  #|        if (!response.ok || !/javascript/.test(response.headers.get('Content-Type') || '')) throw new Error('Mermaid unavailable');
  #|        return response.text();
  #|      }).catch(error => { bundle = undefined; throw error; });
  #|      const source = await bundle;
  #|      frame = document.createElement('iframe');
  #|      frame.setAttribute('sandbox', 'allow-scripts');
  #|      frame.setAttribute('aria-hidden', 'true');
  #|      frame.referrerPolicy = 'no-referrer';
  #|      frame.tabIndex = -1;
  #|      frame.style.cssText = 'position:fixed;top:0;left:0;width:100%;height:600px;opacity:0;pointer-events:none;border:0';
  #|      const nonce = Array.from(crypto.getRandomValues(new Uint8Array(16)), byte => byte.toString(16).padStart(2, '0')).join('');
  #|      frame.srcdoc = '<!doctype html><meta charset="utf-8">' +
  #|        '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'nonce-' + nonce + '\'; style-src \'unsafe-inline\'; img-src data:; base-uri \'none\'; form-action \'none\'">' +
  #|        '<body><script nonce="' + nonce + '">' + source + '</script></body>';
  #|      frameReady = new Promise((resolve, reject) => {
  #|        const timer = setTimeout(() => reject(new Error('Mermaid frame unavailable')), 8000);
  #|        frame.addEventListener('load', () => {
  #|          const channel = new MessageChannel();
  #|          port = channel.port1;
  #|          port.onmessage = ({ data }) => {
  #|            if (data?.kind !== 'mermaid-ready') return;
  #|            clearTimeout(timer);
  #|            resolve(port);
  #|          };
  #|          frame.contentWindow.postMessage({ kind: 'mermaid-connect' }, '*', [channel.port2]);
  #|        }, { once: true });
  #|        document.body.append(frame);
  #|      });
  #|      return frameReady;
  #|    }
  #|    return (source, dark, current) => {
  #|      const job = queue.then(async () => {
  #|        if (!current()) return;
  #|        try {
  #|          const channel = await connect();
  #|          if (!current()) return;
  #|          const id = ++request;
  #|          return await new Promise((resolve, reject) => {
  #|            const timer = setTimeout(() => reject(new Error('Mermaid render timed out')), 5000);
  #|            channel.onmessage = ({ data }) => {
  #|              if (data?.kind !== 'mermaid-result' || data.request !== id) return;
  #|              clearTimeout(timer);
  #|              resolve(data);
  #|            };
  #|            channel.postMessage({ request: id, source, dark });
  #|          });
  #|        } catch {
  #|          disposeFrame();
  #|          return { error: 'unavailable' };
  #|        }
  #|      });
  #|      queue = job.catch(() => {});
  #|      return job;
  #|    };
  #|  })();
  #|  const blocks = new Map();
  #|  const media = matchMedia('(prefers-color-scheme: dark)');
  #|  let frame = 0;
  #|  function bindViewport(panel, viewport) {
  #|    const zoom = panel.querySelector('[data-mermaid-zoom]');
  #|    const zoomIn = panel.querySelector('[data-mermaid-view-action="in"]');
  #|    const zoomOut = panel.querySelector('[data-mermaid-view-action="out"]');
  #|    const minimum = 0.25, maximum = 8;
  #|    let scale = 1, x = 0, y = 0, pointer;
  #|    let suppressClick = false;
  #|    const abort = new AbortController();
  #|    const options = { signal: abort.signal };
  #|    const formatter = () => new Intl.NumberFormat(document.documentElement.lang || undefined, { style: 'percent' });
  #|    let percent = formatter();
  #|    const clamp = (value, min, max) => Math.min(max, Math.max(min, value));
  #|    function paint() {
  #|      const image = viewport.firstElementChild;
  #|      if (!image) return;
  #|      // Stop when the far edge of the diagram reaches the edge of the viewport.
  #|      const limit = (size, available) => Math.ceil((size * scale + available) / 2);
  #|      const maxX = limit(image.offsetWidth, viewport.clientWidth);
  #|      const maxY = limit(image.offsetHeight, viewport.clientHeight);
  #|      x = clamp(x, -maxX, maxX);
  #|      y = clamp(y, -maxY, maxY);
  #|      viewport.style.setProperty('--mermaid-scale', scale);
  #|      viewport.style.setProperty('--mermaid-pan-x', `${x}px`);
  #|      viewport.style.setProperty('--mermaid-pan-y', `${y}px`);
  #|      zoomIn.disabled = scale >= maximum;
  #|      zoomOut.disabled = scale <= minimum;
  #|      const label = percent.format(scale);
  #|      if (zoom.textContent !== label) zoom.textContent = label;
  #|    }
  #|    function changeScale(next, atX = 0, atY = 0) {
  #|      const target = clamp(next, minimum, maximum), ratio = target / scale;
  #|      x = atX + (x - atX) * ratio;
  #|      y = atY + (y - atY) * ratio;
  #|      scale = target;
  #|      paint();
  #|    }
  #|    function stopPan() {
  #|      if (!pointer) return;
  #|      const id = pointer.id;
  #|      pointer = undefined;
  #|      if (viewport.hasPointerCapture(id)) viewport.releasePointerCapture(id);
  #|      viewport.removeAttribute('data-mermaid-panning');
  #|    }
  #|    function reset() {
  #|      stopPan();
  #|      scale = 1;
  #|      x = y = 0;
  #|      paint();
  #|    }
  #|    panel.addEventListener('click', event => {
  #|      const action = event.target.closest('[data-mermaid-view-action]')?.dataset.mermaidViewAction;
  #|      if (!viewport.firstElementChild) return;
  #|      if (action === 'reset') reset();
  #|      else if (action) changeScale(Math.round(scale * (action === 'in' ? 1.25 : 0.8) * 100) / 100);
  #|    }, options);
  #|    panel.addEventListener('wheel', event => {
  #|      if (!viewport.firstElementChild || !event.deltaY || !event.cancelable) return;
  #|      event.preventDefault();
  #|      const box = viewport.getBoundingClientRect();
  #|      const unit = event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? box.height : 1;
  #|      const delta = clamp(event.deltaY * unit, -240, 240);
  #|      changeScale(scale * Math.exp(-delta / 350), event.clientX - box.x - box.width / 2, event.clientY - box.y - box.height / 2);
  #|    }, { ...options, passive: false });
  #|    viewport.addEventListener('pointerdown', event => {
  #|      suppressClick = false;
  #|      if (event.button !== 0 || !event.isPrimary || !viewport.firstElementChild) return;
  #|      pointer = { id: event.pointerId, x: event.clientX, y: event.clientY };
  #|      viewport.setPointerCapture(event.pointerId);
  #|    }, options);
  #|    viewport.addEventListener('pointermove', event => {
  #|      if (event.pointerId !== pointer?.id) return;
  #|      const dx = event.clientX - pointer.x, dy = event.clientY - pointer.y;
  #|      if (!suppressClick && Math.hypot(dx, dy) < 4) return;
  #|      suppressClick = true;
  #|      viewport.setAttribute('data-mermaid-panning', '');
  #|      pointer.x = event.clientX;
  #|      pointer.y = event.clientY;
  #|      x += dx;
  #|      y += dy;
  #|      paint();
  #|    }, options);
  #|    for (const type of ['pointerup', 'pointercancel', 'lostpointercapture']) {
  #|      viewport.addEventListener(type, event => {
  #|        if (event.pointerId === pointer?.id) stopPan();
  #|      }, options);
  #|    }
  #|    viewport.addEventListener('click', event => {
  #|      if (suppressClick) { event.stopPropagation(); suppressClick = false; }
  #|    }, options);
  #|    const resize = new ResizeObserver(paint);
  #|    resize.observe(viewport);
  #|    const locale = new MutationObserver(() => { percent = formatter(); paint(); });
  #|    locale.observe(document.documentElement, { attributeFilter: ['lang'] });
  #|    return { paint, reset, dispose: () => { stopPan(); abort.abort(); resize.disconnect(); locale.disconnect(); } };
  #|  }
  #|  function clear(block) {
  #|    clearTimeout(block.timer);
  #|    if (block.url) {
  #|      URL.revokeObjectURL(block.url);
  #|      block.url = undefined;
  #|    }
  #|  }
  #|  function update(block) {
  #|    const { panel, sourceElement } = block;
  #|    const source = sourceElement.textContent;
  #|    const theme = document.documentElement.dataset.theme;
  #|    const dark = theme ? theme === 'dark' : media.matches;
  #|    if (source === block.source && dark === block.dark && sourceElement === block.renderedSource) return;
  #|    clearTimeout(block.timer);
  #|    const revision = ++block.revision;
  #|    block.source = source;
  #|    block.dark = dark;
  #|    block.renderedSource = sourceElement;
  #|    const destination = panel.querySelector('[data-mermaid-image]');
  #|    function fail(status) {
  #|      clear(block);
  #|      destination.replaceChildren();
  #|      block.viewport.reset();
  #|      panel.dataset.mermaidStatus = status;
  #|    }
  #|    if (!source.trim() || source.length > 16000) { fail('invalid'); return; }
  #|    panel.dataset.mermaidStatus = block.url ? 'updating' : 'loading';
  #|    const current = () => panel.isConnected && blocks.get(panel) === block && revision === block.revision && sourceElement.isConnected && sourceElement.textContent === source;
  #|    block.timer = setTimeout(async () => {
  #|      const result = await runtime(source, dark, current);
  #|      if (!result || !current()) return;
  #|      if (!result.svg) { fail(result.error); return; }
  #|      const image = new Image();
  #|      const url = URL.createObjectURL(new Blob([result.svg], { type: 'image/svg+xml' }));
  #|      image.alt = result.title || panel.dataset.mermaidImageLabel;
  #|      if (result.description) image.setAttribute('aria-description', result.description);
  #|      const width = Math.ceil(result.width), height = Math.ceil(result.height);
  #|      const measured = width > 0 && height > 0 && width <= 1000000 && height <= 1000000;
  #|      if (measured) {
  #|        image.width = width;
  #|        image.height = height;
  #|        image.style.setProperty('--mermaid-measured-width', `${width}px`);
  #|        image.style.setProperty('--mermaid-measured-ratio', `${width} / ${height}`);
  #|      }
  #|      image.draggable = false;
  #|      image.src = url;
  #|      try { await image.decode(); }
  #|      catch {
  #|        URL.revokeObjectURL(url);
  #|        if (current()) fail('invalid');
  #|        return;
  #|      }
  #|      if (!current()) { URL.revokeObjectURL(url); return; }
  #|      const saved = measured && sizeReady(sourceElement.dataset.blockId, source, width, height);
  #|      image.toggleAttribute('data-mermaid-use-saved-size', saved);
  #|      clear(block);
  #|      block.url = url;
  #|      destination.replaceChildren(image);
  #|      panel.dataset.mermaidStatus = 'ready';
  #|      block.viewport.paint();
  #|    }, 240);
  #|  }
  #|  const visibility = new IntersectionObserver(entries => {
  #|    for (const { target, isIntersecting } of entries) {
  #|      const block = blocks.get(target);
  #|      if (block && isIntersecting) { block.visible = true; update(block); }
  #|    }
  #|  }, { rootMargin: '320px' });
  #|  function scan() {
  #|    frame = 0;
  #|    for (const [panel, block] of blocks) {
  #|      if (!root.contains(panel)) {
  #|        visibility.unobserve(panel);
  #|        clear(block);
  #|        block.viewport.dispose();
  #|        blocks.delete(panel);
  #|      }
  #|    }
  #|    for (const panel of root.querySelectorAll('[data-mermaid-preview]')) {
  #|      let block = blocks.get(panel);
  #|      const sourceElement = panel.closest('[data-mermaid-layout]')?.querySelector('[data-code-language="mermaid"]');
  #|      if (!sourceElement) continue;
  #|      if (!block) {
  #|        const viewport = bindViewport(panel, panel.querySelector('[data-mermaid-image]'));
  #|        block = { panel, sourceElement, viewport, revision: 0, visible: false };
  #|        blocks.set(panel, block);
  #|        visibility.observe(panel);
  #|      }
  #|      block.sourceElement = sourceElement;
  #|      if (block.visible) update(block);
  #|    }
  #|  }
  #|  const schedule = () => { if (!frame) frame = requestAnimationFrame(scan); };
  #|  const observer = new MutationObserver(schedule);
  #|  observer.observe(root, { childList: true, characterData: true, subtree: true });
  #|  observer.observe(document.documentElement, { attributeFilter: ['data-theme'] });
  #|  media.addEventListener('change', schedule);
  #|  scan();
  #|  return () => {
  #|    observer.disconnect(); visibility.disconnect();
  #|    media.removeEventListener('change', schedule);
  #|    cancelAnimationFrame(frame);
  #|    for (const block of blocks.values()) { clear(block); block.viewport.dispose(); }
  #|    blocks.clear();
  #|  };
  #|}

///|
#external
priv type MermaidRoot
