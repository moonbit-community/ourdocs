///|
#external
priv type SyntaxBridge

///|
/// DOM range binding, worker transport and scoped lifecycle only.
extern "js" fn syntax_bridge(id : String) -> SyntaxBridge =
  #|id => {
  #|  const blocks = new Map(), byKey = new Map();
  #|  let worker, frame = 0, disposed = false, generation = 0, serial = 0;
  #|  let bracketTarget = null, paintedBracket = null, plainBlock = null;
  #|  const preload = 480, shortSource = 16384, maxSource = 2097152, parserLimit = 16;
  #|  // These roles follow the capture kinds in highlight_worker/highlights.mbt.
  #|  const roles = ['comment', 'string', 'keyword', 'constant', 'type', 'function', 'punctuation'];
  #|  const names = roles.map((_, i) => 'syntax-' + id + '-' + (i + 1));
  #|  const bracketName = 'syntax-' + id + '-bracket';
  #|  const style = document.createElement('style');
  #|  style.textContent = names.map((name, i) => '.blocks-code-block::highlight(' + name + ') { color: var(--blocks-syntax-' + roles[i] + '); }').join('\n');
  #|  style.textContent += '\n.blocks-code-block::highlight(' + bracketName +
  #|    ') { color: var(--blocks-code-selection-text); background-color: var(--blocks-code-selection); text-decoration: underline; }';
  #|  document.head.append(style);
  #|  const packet = (kind,b) => ({kind,key:b.key,language:b.language,revision:b.revision,base:b.sentRevision||0,source:'',from:b.from||0,to:b.to||0,changes:[],request:++serial});
  #|  function closeParser(b) {
  #|    clearTimeout(b.timer);
  #|    if (b.open && worker) worker.postMessage(packet('close',b));
  #|    b.open = false;
  #|    b.flight = null;
  #|  }
  #|  function retire(b) {
  #|    closeParser(b);
  #|    byKey.delete(b.key);
  #|  }
  #|  function stop(reason) {
  #|    worker?.terminate();worker=null;
  #|    for(const b of blocks.values()){clearTimeout(b.timer);b.flight=null;b.open=false;b.failed=reason;b.ranges=[];}
  #|    clearBracket();
  #|    schedule();
  #|  }
  #|  function send(message,b) {
  #|    if(disposed)return;
  #|    try {
  #|      if(!worker) {
  #|        const build=document.querySelector('meta[name="ourdocs-build"]')?.content;
  #|        const prefix=/^[a-f0-9]{64}$/.test(build||'')?'/shell/'+build:'';
  #|        worker = new Worker(prefix + '/syntax/v1/worker.js');
  #|        const owner=worker;
  #|        worker.onerror=()=>{if(worker===owner)stop('Syntax worker unavailable');};
  #|        worker.onmessage=({data})=>{
  #|          if(disposed||worker!==owner)return;
  #|          const current=byKey.get(data.key);
  #|          if(!current||current.flight?.request!==data.request)return;
  #|          const sent=current.flight;current.flight=null;clearTimeout(current.timer);
  #|          if (sent.kind === 'bracket') {
  #|            if (sent.revision === current.revision) {
  #|              current.bracketResult = { caret: sent.from, offset: data.offset,
  #|                partner: data.error || data.revision !== sent.revision ? -1 : data.partner };
  #|            }
  #|            paintBracket();
  #|            flush(current);
  #|            return;
  #|          }
  #|          if(data.error||data.revision!==sent.revision){current.failed=data.error||'Syntax revision mismatch';current.ranges=[];}
  #|          else {
  #|            current.sentRevision=data.revision;
  #|            if(current.language!=='text')current.stats={full:data.full,incremental:data.incremental,parseMs:data.parseMs,engine:data.engine};
  #|            if(data.revision===current.revision)current.ranges=data.ranges;
  #|            current.appliedFrom=sent.from;current.appliedTo=sent.to;
  #|          }
  #|          flush(current);schedule();
  #|        };
  #|      }
  #|      b.flight=message;b.timer=setTimeout(()=>stop('Syntax worker time budget exceeded'),5000);
  #|      worker.postMessage(message);
  #|    }catch(_){stop('Syntax worker unavailable');}
  #|  }
  #|  function flush(b) {
  #|    if(b.flight||b.failed||!b.visible||b.text.length>maxSource)return;
  #|    if(!b.open) {
  #|      if([...blocks.values()].filter(item=>item.open).length>=parserLimit)return;
  #|      b.open=true;b.changes=[];send({...packet('open',b),source:b.text},b);
  #|    }else if(b.changes.length){const changes=b.changes;b.changes=[];send({...packet('edit',b),changes},b);}
  #|    else if(b.appliedFrom!==b.from||b.appliedTo!==b.to)send(packet('query',b),b);
  #|    else if (bracketTarget?.block === b && b.bracketResult?.caret !== bracketTarget.caret) {
  #|      send({ ...packet('bracket', b), from: bracketTarget.caret }, b);
  #|    }
  #|  }
  #|  function clearBracket() {
  #|    if (!paintedBracket) return;
  #|    CSS.highlights.get(bracketName)?.clear();
  #|    CSS.highlights.delete(bracketName);
  #|    paintedBracket = null;
  #|  }
  #|  function paintBracket() {
  #|    const block = bracketTarget?.block, result = block?.bracketResult;
  #|    if (!block?.visible || block.failed || result?.caret !== bracketTarget.caret || !(result.partner >= 0)) {
  #|      clearBracket();
  #|      return;
  #|    }
  #|    const element = document.getElementById(id)?.querySelector('[data-block-id="' + CSS.escape(block.id) + '"]');
  #|    const node = element?.firstChild;
  #|    if (node?.nodeType !== Node.TEXT_NODE || node.data !== block.text ||
  #|        element.closest('[data-folded-content]')) {
  #|      clearBracket();
  #|      return;
  #|    }
  #|    if (paintedBracket?.node === node && paintedBracket.result === result) return;
  #|    clearBracket();
  #|    const range = offset => new StaticRange({ startContainer: node, startOffset: offset,
  #|      endContainer: node, endOffset: offset + 1 });
  #|    const highlight = new Highlight(range(result.offset), range(result.partner));
  #|    highlight.priority = -1;
  #|    CSS.highlights.set(bracketName, highlight);
  #|    paintedBracket = { node, result };
  #|  }
  #|  function focusBracket(id, caret) {
  #|    const block = blocks.get(id);
  #|    const plain = block?.language === 'text' ? block : null;
  #|    if (plainBlock && plainBlock !== plain) {
  #|      closeParser(plainBlock);
  #|      plainBlock.visible = false;
  #|    }
  #|    plainBlock = plain;
  #|    const next = block?.bracketMatching &&
  #|      (/[()[\]{}]/.test(block.text[caret] ?? '') || /[()[\]{}]/.test(block.text[caret - 1] ?? ''))
  #|      ? { block, caret } : null;
  #|    if (bracketTarget?.block !== next?.block || bracketTarget?.caret !== next?.caret) {
  #|      bracketTarget = next;
  #|      paintBracket();
  #|      if (next && block.visible) flush(block);
  #|      else if (next) schedule();
  #|    } else if (next) {
  #|      paintBracket();
  #|    }
  #|  }
  #|  function diff(old,text) {
  #|    let start=0,end=old.length,next=text.length;
  #|    while(start<end&&start<next&&old[start]===text[start])start++;
  #|    while(end>start&&next>start&&old[end-1]===text[next-1]){end--;next--;}
  #|    const low=(s,i)=>i>0&&i<s.length&&s.charCodeAt(i)>=0xdc00&&s.charCodeAt(i)<=0xdfff;
  #|    if(low(old,start)||low(text,start))start--;
  #|    if(low(old,end)||low(text,next)){end++;next++;}
  #|    return {start,end,text:text.slice(start,next)};
  #|  }
  #|  function sync(leaves) {
  #|    if(disposed)return;const keep=new Set();
  #|    for(const leaf of leaves) {
  #|      if(!leaf.language || (leaf.language === 'text' && !leaf.bracket_matching))continue;
  #|      keep.add(leaf.id);let b=blocks.get(leaf.id);
  #|      if(b&&b.language!==leaf.language){retire(b);blocks.delete(leaf.id);b=null;}
  #|      if(!b){b={id:leaf.id,key:leaf.id+':'+(++generation),language:leaf.language,text:leaf.text,revision:1,changes:[],ranges:[],visible:false};blocks.set(leaf.id,b);byKey.set(b.key,b);}
  #|      else if(b.text!==leaf.text) {
  #|        if(b.open)b.changes.push(diff(b.text,leaf.text));
  #|        b.text=leaf.text;b.revision++;b.ranges=[];
  #|        b.bracketResult=null;
  #|        if(b.text.length>maxSource){retire(b);b.failed='Syntax size budget exceeded';}
  #|        flush(b);
  #|      }
  #|      b.bracketMatching=leaf.bracket_matching;
  #|    }
  #|    for(const [key,b]of blocks)if(!keep.has(key)){retire(b);blocks.delete(key);}
  #|    if (bracketTarget) focusBracket(bracketTarget.block.id, bracketTarget.caret);
  #|    else if (plainBlock && blocks.get(plainBlock.id) !== plainBlock) plainBlock = null;
  #|    schedule();
  #|  }
  #|  function wrappedOffset(node, y) {
  #|    const probe = document.createRange();
  #|    let low = 0, high = node.length;
  #|    while (low < high) {
  #|      const mid = Math.floor((low + high) / 2);
  #|      probe.setStart(node, mid);
  #|      probe.setEnd(node, mid + 1);
  #|      if (probe.getBoundingClientRect().bottom < y) low = mid + 1;
  #|      else high = mid;
  #|    }
  #|    return low;
  #|  }
  #|  function schedule(){if(!frame&&!disposed)frame=requestAnimationFrame(paint);}
  #|  function paint() {
  #|    frame=0;if(disposed||typeof Highlight!=='function'||!CSS.highlights)return;const surface=document.getElementById(id);if(!surface)return;
  #|    const groups=names.map(()=>new Highlight());
  #|    const elements=new Map([...surface.querySelectorAll('.blocks-code-block[data-block-id]')].map(el=>[el.dataset.blockId,el]));
  #|    const pane = surface.closest('[data-editor-scrollport]')?.getBoundingClientRect();
  #|    const paneTop = Math.max(0, pane?.top ?? 0), paneBottom = Math.min(innerHeight, pane?.bottom ?? innerHeight);
  #|    const top = paneTop - preload, bottom = paneBottom + preload;
  #|    const nearby = [];
  #|    for(const b of blocks.values()) {
  #|      if (b.language === 'text' && !(plainBlock === b && (b.open || bracketTarget?.block === b))) continue;
  #|      const el = elements.get(b.id);
  #|      const viewport = el?.parentElement.dataset.codeScroll === 'true' ? el.parentElement.getBoundingClientRect() : null;
  #|      const bounds = viewport ?? el?.getBoundingClientRect();
  #|      b.visible = false;
  #|      if (bounds?.height && bounds.bottom > top && bounds.top < bottom) {
  #|        const distance = Math.max(0, paneTop - bounds.bottom, bounds.top - paneBottom);
  #|        nearby.push({ b, el, viewport, bounds, distance });
  #|      } else {
  #|        if (b.open && !b.flight) closeParser(b);
  #|        b.ranges = [];
  #|      }
  #|    }
  #|    // Prefetch must not consume the slots needed for code inside the viewport.
  #|    nearby.sort((a, b) => Number(b.b === bracketTarget?.block) -
  #|      Number(a.b === bracketTarget?.block) || a.distance - b.distance);
  #|    let slots = parserLimit;
  #|    for (const { b, el } of nearby) {
  #|      b.visible = slots > 0 && !b.failed && b.text.length <= maxSource && el.textContent === b.text;
  #|      if (b.visible) slots--;
  #|      else if (b.open && !b.flight) closeParser(b);
  #|    }
  #|    for (const { b, el, viewport, bounds } of nearby) {
  #|      if (el.textContent !== b.text || (!b.visible && !b.ranges.length)) continue;
  #|      const node = el.firstChild;
  #|      let from = 0, to = 0;
  #|      if (b.language === 'text') {
  #|        to = 0;
  #|      } else if (b.text.length <= shortSource) {
  #|        to = b.text.length;
  #|      } else {
  #|        const rangeTop = Math.max(top, (viewport?.top ?? top) - 220);
  #|        const rangeBottom = Math.min(bottom, (viewport?.bottom ?? bottom) + 220);
  #|        const h = parseFloat(getComputedStyle(el).lineHeight) || 22;
  #|        if (el.dataset.wordWrap === 'true' && node?.nodeType === Node.TEXT_NODE) {
  #|          from = wrappedOffset(node, rangeTop - 8 * h);
  #|          to = wrappedOffset(node, rangeBottom + 8 * h);
  #|        } else {
  #|          const rect = viewport ? el.getBoundingClientRect() : bounds;
  #|          const lines = b.text.split('\n');
  #|          const first = Math.max(0, Math.floor((rangeTop - rect.top) / h) - 8);
  #|          const last = Math.min(lines.length, Math.ceil((rangeBottom - rect.top) / h) + 8);
  #|          for (let i = 0; i < last; i++) {
  #|            to += lines[i].length + 1;
  #|            if (i < first) from += lines[i].length + 1;
  #|          }
  #|        }
  #|      }
  #|      b.from = Math.min(from, b.text.length);
  #|      b.to = Math.min(to, b.text.length);
  #|      flush(b);
  #|      if (node?.nodeType !== Node.TEXT_NODE) continue;
  #|      for(const range of b.ranges)if(range.start>=0&&range.end<=node.length&&range.start<range.end&&range.kind>=1&&range.kind<=7)groups[range.kind-1].add(new StaticRange({startContainer:node,startOffset:range.start,endContainer:node,endOffset:range.end}));
  #|    }
  #|    for(let i=0;i<names.length;i++){CSS.highlights.get(names[i])?.clear();if(groups[i].size){groups[i].priority=-2;CSS.highlights.set(names[i],groups[i]);}else CSS.highlights.delete(names[i]);}
  #|    paintBracket();
  #|  }
  #|  return {sync,schedule,focusBracket,stats:()=>[...blocks.values()].filter(b=>b.language!=='text').map(b=>({key:b.id,revision:b.revision,pending:!!b.flight,error:b.failed,...b.stats})),dispose(){disposed=true;cancelAnimationFrame(frame);clearBracket();for(const b of blocks.values())clearTimeout(b.timer);worker?.terminate();for(const name of names){CSS.highlights?.get(name)?.clear();CSS.highlights?.delete(name);}blocks.clear();byKey.clear();style.remove();}};
  #|}
