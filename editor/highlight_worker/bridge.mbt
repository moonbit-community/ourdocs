///|
#external
type Parser

///|
extern "js" fn listen(callback : (String) -> Unit) -> Unit =
  #|callback => { self.onmessage = e => callback(JSON.stringify(e.data)); }

///|
extern "js" fn reply(raw : String) -> Unit =
  #|raw => self.postMessage(JSON.parse(raw))

///|
extern "js" fn create_parser(
  language : String,
  callback : (Parser, String) -> Unit,
) -> Unit =
  #|(language, callback) => {
  #|  const root = new URL('./', self.location.href);
  #|  const runtime = globalThis.ourdocsSyntaxRuntime ??= import(new URL('runtime.mjs', root)).then(async api => {
  #|    await api.Parser.init({ locateFile: name => new URL(name, root).href });
  #|    return api;
  #|  });
  #|  const registry = globalThis.ourdocsSyntaxRegistry ??= import(new URL('languages.mjs', root));
  #|  const assets = globalThis.ourdocsSyntaxAssets ??= new Map();
  #|  if (!assets.has(language)) assets.set(language, Promise.all([runtime, registry]).then(async ([api, { default: integrity }]) => {
  #|    if (Object.hasOwn(integrity, language)) {
  #|      const path = '../languages/' + language;
  #|      const [wasm, query] = await Promise.all([
  #|        fetch(new URL(path + '.wasm', root), { integrity: integrity[language].wasm }),
  #|        fetch(new URL(path + '.scm', root), { integrity: integrity[language].scm }),
  #|      ]);
  #|      if (!wasm.ok || !query.ok) throw new Error('Missing grammar or highlight query');
  #|      const grammar = await api.Language.load(new Uint8Array(await wasm.arrayBuffer()));
  #|      return { api, grammar, source: await query.text() };
  #|    }
  #|    const grammar = await api.Language.load(new URL(language + '.wasm', root).href);
  #|    const response = await fetch(new URL(language + '.scm', root));
  #|    if (!response.ok) throw new Error('Missing highlight query');
  #|    return { api, grammar, source: await response.text() };
  #|  }).catch(error => {
  #|    assets.delete(language);
  #|    throw error;
  #|  }));
  #|  assets.get(language).then(({api,grammar,source}) => {
  #|    const parser = new api.Parser(); parser.setLanguage(grammar);
  #|    try { const query = new api.Query(grammar, source); callback({ parser, query, tree: null, full: 0, incremental: 0 }, ''); }
  #|    catch(error) { parser.delete(); throw error; }
  #|  }).catch(error => callback({}, String(error)));
  #|}

///|
extern "js" fn parse(
  parser : Parser,
  source : String,
  raw_edits : String,
  from : Int32,
  to : Int32,
) -> String =
  #|(entry, source, raw, from, to) => {
  #|  const start = performance.now(), edits = JSON.parse(raw);
  #|  if (entry.tree) for (const edit of edits) entry.tree.edit(edit);
  #|  if (!entry.tree || edits.length) {
  #|    const old = entry.tree;
  #|    const tree = entry.parser.parse(source, old, { progressCallback: () => performance.now() - start > 150 });
  #|    if (!tree) { entry.parser.reset(); throw new Error('Syntax parse budget exceeded'); }
  #|    entry.tree = tree; if (old) { old.delete(); entry.incremental++; } else entry.full++;
  #|  }
  #|  const captures = entry.query.captures(entry.tree.rootNode, { startIndex: from, endIndex: to, progressCallback: () => { if(performance.now()-start>200)throw new Error('Syntax query budget exceeded'); } });
  #|  if(captures.length>20000)throw new Error('Syntax capture budget exceeded');
  #|  return JSON.stringify({captures:captures.map(c=>({start:c.node.startIndex,end:c.node.endIndex,name:c.name})),full:entry.full,incremental:entry.incremental,length:entry.tree.rootNode.endIndex,hasError:entry.tree.rootNode.hasError,parseMs:performance.now()-start});
  #|}

///|
extern "js" fn destroy(parser : Parser) -> Unit =
  #|entry => { entry.tree?.delete(); entry.query.delete(); entry.parser.delete(); }

///|
extern "js" fn safe_parse(
  parser : Parser,
  source : String,
  edits : String,
  from : Int32,
  to : Int32,
  callback : (String, String) -> Unit,
) -> Unit =
  #|(entry, source, edits, from, to, callback) => { try { callback(globalThis.ourdocsParse(entry,source,edits,from,to),''); } catch(e) { callback('',String(e)); } }

///|
extern "js" fn expose(
  f : (Parser, String, String, Int32, Int32) -> String,
) -> Unit =
  #|f => { globalThis.ourdocsParse=f; }
