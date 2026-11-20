///|
fn code_resize_handle(
  block : String,
  body : String,
  label : String,
  disabled : Bool,
) -> @html.Html {
  @html.div(
    class="blocks-code-resize",
    attrs=@html.Attrs::build()
      .contenteditable("false")
      .role("separator")
      .tabindex(if disabled { -1 } else { 0 })
      .aria_orientation("horizontal")
      .aria_controls(body)
      .aria_label(label)
      .aria_disabled(disabled.to_string())
      .data_set("code-resize", block),
    @html.nothing,
  )
}

///|
priv suberror CodeResizeBinding {
  CodeResizeBinding(String, @rabbita.Emit[@core.Command])
}

///|
fn code_resize_subscription(
  editor_id : String,
  emit : @rabbita.Emit[@core.Command],
) -> @sub.Sub {
  @sub.custom_sub(
    "code-resize:" + editor_id,
    Local,
    CodeResizeBinding(editor_id, emit),
    @sub.SubLoader(load_code_resize),
  )
}

///|
fn load_code_resize(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is CodeResizeBinding(id, emit) else { return None }
  let mut tagger = emit
  let dispose = attach_code_resize(id, (block, pixels) => {
    scheduler.add(
      tagger(
        ResizeCodeBlock(block, if pixels > 0 { Some(pixels) } else { None }),
      ),
    )
  })
  Some({
    unload: _ => dispose(),
    update_tagger: payload => {
      if payload is CodeResizeBinding(_, next) {
        tagger = next
      }
    },
  })
}

///|
// Pointer capture and layout measurements stay in the browser. The editor
// stores only the final height, so dragging does not rerender the document.
extern "js" fn attach_code_resize(
  id : String,
  resize : (String, Int32) -> Unit,
) -> () -> Unit =
  #|(id, resize) => {
  #|  const abort = new AbortController(), options = { signal: abort.signal };
  #|  const previewProperty = '--blocks-code-preview-height';
  #|  let drag = null, focused = null;
  #|  function handle(target) {
  #|    const grip = target?.closest?.('[data-code-resize]');
  #|    return grip?.isConnected && grip.getAttribute('aria-disabled') === 'false' &&
  #|      grip.closest('.blocks-surface')?.id === id ? grip : null;
  #|  }
  #|  function measure(grip) {
  #|    const frame = grip.parentElement;
  #|    const body = frame.querySelector(':scope > .blocks-code-body');
  #|    const height = frame.offsetHeight, chrome = height - body.clientHeight;
  #|    const minimum = Math.ceil(parseFloat(getComputedStyle(body).minBlockSize));
  #|    const min = height - body.offsetHeight + minimum;
  #|    // Short blocks can grow beyond their source without reducing the range for long blocks.
  #|    const max = Math.max(min, innerHeight, chrome + body.scrollHeight);
  #|    return { frame, height, min, max };
  #|  }
  #|  function sync(grip) {
  #|    const { min, max, height } = measure(grip);
  #|    grip.setAttribute('aria-valuemin', String(min));
  #|    grip.setAttribute('aria-valuemax', String(max));
  #|    grip.setAttribute('aria-valuenow', String(height));
  #|  }
  #|  const observer = new ResizeObserver(() => { if (focused?.isConnected) sync(focused); });
  #|  function finish(cancel) {
  #|    if (!drag) return;
  #|    const { grip, frame, pointer, original, height } = drag;
  #|    drag = null;
  #|    grip.removeAttribute('data-code-resizing');
  #|    if (grip.hasPointerCapture(pointer)) grip.releasePointerCapture(pointer);
  #|    if (!cancel && height !== original && handle(grip)) {
  #|      resize(grip.dataset.codeResize, height);
  #|      requestAnimationFrame(() => {
  #|        if (drag?.frame !== frame) frame.style.removeProperty(previewProperty);
  #|      });
  #|    } else {
  #|      frame.style.removeProperty(previewProperty);
  #|      if (handle(grip)) sync(grip);
  #|    }
  #|  }
  #|  document.addEventListener('focusin', event => {
  #|    observer.disconnect();
  #|    focused = handle(event.target);
  #|    if (focused) {
  #|      observer.observe(focused.parentElement);
  #|      sync(focused);
  #|    }
  #|  }, options);
  #|  document.addEventListener('pointerdown', event => {
  #|    const grip = handle(event.target);
  #|    if (!grip || drag || event.button !== 0 || !event.isPrimary) return;
  #|    event.preventDefault();
  #|    grip.focus({ preventScroll: true });
  #|    const size = measure(grip);
  #|    drag = {
  #|      ...size, grip, pointer: event.pointerId, start: event.clientY,
  #|      original: size.height,
  #|    };
  #|    grip.setPointerCapture(event.pointerId);
  #|  }, options);
  #|  document.addEventListener('pointermove', event => {
  #|    if (event.pointerId !== drag?.pointer) return;
  #|    if (!handle(drag.grip)) { finish(true); return; }
  #|    const delta = event.clientY - drag.start;
  #|    if (!drag.grip.hasAttribute('data-code-resizing') && Math.abs(delta) < 3) return;
  #|    event.preventDefault();
  #|    drag.grip.setAttribute('data-code-resizing', '');
  #|    drag.height = Math.round(Math.max(drag.min, Math.min(drag.max, drag.original + delta)));
  #|    drag.frame.style.setProperty(previewProperty, drag.height + 'px');
  #|    sync(drag.grip);
  #|  }, options);
  #|  document.addEventListener('pointerup', event => {
  #|    if (event.pointerId === drag?.pointer) finish(false);
  #|  }, options);
  #|  for (const name of ['pointercancel', 'lostpointercapture']) {
  #|    document.addEventListener(name, event => {
  #|      if (event.pointerId === drag?.pointer) finish(true);
  #|    }, options);
  #|  }
  #|  window.addEventListener('blur', () => finish(true), options);
  #|  window.addEventListener('resize', () => finish(true), options);
  #|  document.addEventListener('dblclick', event => {
  #|    const grip = handle(event.target);
  #|    if (!grip) return;
  #|    event.preventDefault();
  #|    resize(grip.dataset.codeResize, 0);
  #|  }, options);
  #|  document.addEventListener('keydown', event => {
  #|    const grip = handle(event.target);
  #|    if (!grip || event.isComposing || event.altKey || event.ctrlKey || event.metaKey) return;
  #|    if (drag) {
  #|      if (event.key === 'Escape') {
  #|        event.preventDefault();
  #|        finish(true);
  #|      }
  #|      return;
  #|    }
  #|    const size = measure(grip);
  #|    let height;
  #|    switch (event.key) {
  #|      case 'ArrowUp':
  #|      case 'ArrowDown': {
  #|        const delta = (event.shiftKey ? 32 : 8) * (event.key === 'ArrowUp' ? -1 : 1);
  #|        height = Math.max(size.min, Math.min(size.max, size.height + delta));
  #|        break;
  #|      }
  #|      case 'Home': height = size.min; break;
  #|      case 'End': height = size.max; break;
  #|      case 'Enter': height = 0; break;
  #|      default: return;
  #|    }
  #|    event.preventDefault();
  #|    if (height !== size.height) {
  #|      resize(grip.dataset.codeResize, height);
  #|    }
  #|  }, options);
  #|  return () => {
  #|    finish(true);
  #|    abort.abort();
  #|    observer.disconnect();
  #|  };
  #|}
