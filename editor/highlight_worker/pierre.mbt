///|
#external
type Tokenizer

///|
extern "js" fn prepare_tokenizer(
  language : String,
  callback : (Tokenizer, String) -> Unit,
) -> Unit =
  #|(language, callback) => {
  #|  const module = globalThis.ourdocsPierre ??= import(new URL('pierre.mjs', self.location.href)).then(api => ({
  #|    LiveTokenizer: api.LiveTokenizer,
  #|    tokenNames: api.tokenNames,
  #|    // Raw records carry roles. OurDocs applies its existing CSS palette.
  #|    theme: { name: 'OurDocs', appearance: 'light', style: { syntax: {} } },
  #|  }));
  #|  module.then(api => {
  #|    const lang = language === 'commonlisp' ? 'lisp' : language;
  #|    callback({ ...api, lang, full: 0, incremental: 0 }, '');
  #|  }, error => callback({}, String(error)));
  #|}

///|
extern "js" fn tokenize(
  tokenizer : Tokenizer,
  source : String,
  raw_edit : String,
  from : Int32,
  to : Int32,
  callback : (String, String) -> Unit,
) -> Unit =
  #|(entry, source, raw, from, to, callback) => {
  #|  let result;
  #|  try {
  #|    const started = performance.now();
  #|    const edit = JSON.parse(raw);
  #|    const lineAt = (starts, offset) => {
  #|      let low = 0, high = starts.length;
  #|      while (low + 1 < high) {
  #|        const middle = Math.floor((low + high) / 2);
  #|        if (starts[middle] <= offset) low = middle;
  #|        else high = middle;
  #|      }
  #|      return low;
  #|    };
  #|    if (!entry.tokenizer) {
  #|      entry.tokenizer = new entry.LiveTokenizer({ lang: entry.lang, code: source, theme: entry.theme });
  #|      entry.full++;
  #|    } else if (edit) {
  #|      const { start, end, text } = edit;
  #|      const positionAt = offset => {
  #|        const line = lineAt(entry.starts, offset);
  #|        return { line, character: offset - entry.starts[line] };
  #|      };
  #|      const from = positionAt(start), to = positionAt(end);
  #|      entry.tokenizer.applyEdits([{ range: { start: from, end: to }, newText: text }]);
  #|      const lineStarts = [...text.matchAll(/\n/g)].map(match => start + match.index + 1);
  #|      const delta = text.length - (end - start);
  #|      const starts = entry.starts;
  #|      if (lineStarts.length !== to.line - from.line || delta !== 0) {
  #|        entry.starts = starts.slice(0, from.line + 1)
  #|          .concat(lineStarts, starts.slice(to.line + 1).map(offset => offset + delta));
  #|      } else if (lineStarts.length) {
  #|        for (let i = 0; i < lineStarts.length; i++) starts[from.line + 1 + i] = lineStarts[i];
  #|      }
  #|      entry.incremental++;
  #|    }
  #|    if (!entry.starts) {
  #|      entry.starts = [0];
  #|      for (const terminator of source.matchAll(/\n/g)) entry.starts.push(terminator.index + 1);
  #|    }
  #|    if (performance.now() - started > 150) throw new Error('Syntax parse budget exceeded');
  #|    const captures = [];
  #|    const first = lineAt(entry.starts, from), last = lineAt(entry.starts, to - 1);
  #|    for (let line = first; from < to && line <= last; line++) {
  #|      const { data, format } = entry.tokenizer.getLineRecords(line);
  #|      const base = entry.starts[line], wide = format === 'wide32';
  #|      let start = base;
  #|      for (let i = 0; i < data.length; i += wide ? 2 : 1) {
  #|        const record = data[i];
  #|        const end = base + (wide ? record : record & 0xffffff);
  #|        const kind = wide ? data[i + 1] : record >>> 24;
  #|        if (kind && end > from && start < to) {
  #|          if (captures.length >= 20000) throw new Error('Syntax capture budget exceeded');
  #|          captures.push({ start, end, name: entry.tokenNames[kind] });
  #|        }
  #|        start = end;
  #|        if (start >= to) break;
  #|      }
  #|      if (performance.now() - started > 200) throw new Error('Syntax query budget exceeded');
  #|    }
  #|    result = JSON.stringify({
  #|      captures, full: entry.full, incremental: entry.incremental,
  #|      length: source.length, parseMs: performance.now() - started, engine: 'pierre',
  #|    });
  #|  } catch (error) {
  #|    callback('', String(error));
  #|    return;
  #|  }
  #|  callback(result, '');
  #|}

///|
extern "js" fn dispose_tokenizer(tokenizer : Tokenizer) -> Unit =
  #|entry => entry.tokenizer?.dispose()
