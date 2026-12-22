import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, readFile, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createHash } from 'node:crypto';
import { runInNewContext } from 'node:vm';
import { gunzipSync } from 'node:zlib';
import { shellAssets } from './shell-assets.mjs';

const publishFixture = directory => shellAssets(directory, { includeOffice: false });

test('shell publishing binds immutable HTML/assets and is deterministic', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'ourdocs-shell-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  await mkdir(join(dir, 'syntax/v1'), { recursive: true });
  const grammar = Buffer.from('grammar'), sha = createHash('sha256').update(grammar).digest('hex');
  for (const [path, value] of [
    ['index.html', '<html><head><link href="/styles.css"><link href="/katex/katex.min.css"><script src="/katex/katex.min.js"></script><script src="/app.js"></script></head><body></body></html>'],
    ['app.js', 'app'], ['styles.css', 'style'], ['editor.css', 'editor'], ['favicon.svg', 'icon'],
    ['syntax/v1/manifest.json', JSON.stringify({'/syntax/v1/moonbit.wasm':sha})], ['syntax/v1/moonbit.wasm', grammar],
  ]) await writeFile(join(dir, path), value);
  const manifest = await publishFixture(dir), html = await readFile(join(dir, 'index.html'), 'utf8');
  assert.match(html, new RegExp('/shell/' + manifest.build + '/app.js'));
  assert.match(html, new RegExp('/shell/' + manifest.build + '/katex/katex.min.css'));
  assert.ok(manifest.files['/katex/katex.min.js']);
  const mermaid = '/mermaid/render.js';
  assert.equal(Object.hasOwn(manifest.files, mermaid), false);
  assert.equal(manifest.lazyMermaid[mermaid], createHash('sha256')
    .update(await readFile(join(dir, 'shell', manifest.build, mermaid))).digest('hex'));
  for (const name of ['pdf.mjs', 'pdf.worker.mjs', 'pdf_viewer.mjs', 'pdf_viewer.css', 'wasm/openjpeg.wasm']) {
    const path = '/pdf/' + name;
    assert.equal(Object.hasOwn(manifest.files, path), false);
    assert.ok((await readFile(join(dir, 'shell', manifest.build, path))).length > 0);
  }
  assert.ok(Object.keys(manifest.files).some(path => path.startsWith('/katex/fonts/')));
  assert.match(html, new RegExp('ourdocs-build" content="' + manifest.build));
  for (const [path, digest] of Object.entries(manifest.files)) {
    const bytes = await readFile(join(dir, 'shell', manifest.build, path));
    assert.equal(createHash('sha256').update(bytes).digest('hex'), digest);
  }
  assert.deepEqual(await publishFixture(dir), manifest);
  await writeFile(join(dir, 'app.js'), '#| invalid interop');
  await assert.rejects(publishFixture(dir), SyntaxError);
  assert.equal(await readFile(join(dir, 'index.html'), 'utf8'), html);
  await writeFile(join(dir, 'app.js'), 'const appVersion = 2;');
  const next = await publishFixture(dir);
  assert.notEqual(next.build, manifest.build);
  assert.equal(await readFile(join(dir, 'shell', manifest.build, 'app.js'), 'utf8'), 'app');

  await mkdir(join(dir, 'syntax/languages'));
  const optional = {};
  for (const lang of ['rust', 'go', 'java', 'c', 'cpp', 'csharp', 'ruby', 'php', 'ocaml', 'wat', 'make', 'asm', 'commonlisp', 'scheme']) {
    for (const extension of ['wasm', 'scm']) {
      const path = '/syntax/languages/' + lang + '.' + extension;
      await writeFile(join(dir, path), grammar);
      optional[path] = sha;
    }
  }
  const syntaxIndex = join(dir, 'syntax/languages/manifest.json');
  await writeFile(syntaxIndex, JSON.stringify(optional));
  const withOptional = await publishFixture(dir);
  assert.notEqual(withOptional.build, next.build);
  assert.deepEqual(Object.keys(withOptional.files), Object.keys(next.files));
  assert.deepEqual(withOptional.lazySyntax, optional);
  const requiredSyntaxFiles = Object.keys(withOptional.files).filter(path => path.startsWith('/syntax/v1/') && !path.endsWith('/manifest.json'));
  assert.ok(requiredSyntaxFiles.length <= 32, 'the required syntax cohort fits previous service-worker limits');
  assert.ok(Object.keys(withOptional.files).length <= 64, 'the complete required cohort fits the service-worker manifest limit');
  assert.ok(Object.keys(withOptional.lazySyntax).every(path => !Object.hasOwn(withOptional.files, path)));
  const path = '/syntax/languages/ocaml.wasm';
  assert.deepEqual(await readFile(join(dir, 'shell', withOptional.build, path)), grammar);
  assert.deepEqual(await publishFixture(dir), withOptional);
  await writeFile(join(dir, path), 'changed');
  await assert.rejects(publishFixture(dir), /Syntax digest mismatch/);
  optional[path] = createHash('sha256').update('changed').digest('hex');
  await writeFile(syntaxIndex, JSON.stringify(optional));
  assert.notEqual((await publishFixture(dir)).build, withOptional.build);
});

test('compressed app bundles decode to the bytes recorded in the manifest', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'ourdocs-compressed-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  await mkdir(join(dir, 'syntax/v1'), { recursive: true });
  const app = Buffer.from('/*' + 'application bundle '.repeat(4000) + '*/');
  const sha = value => createHash('sha256').update(value).digest('hex');
  for (const [path, bytes] of [
    ['index.html', '<html><head></head></html>'], ['app.js', app], ['styles.css', 'style'],
    ['editor.css', 'editor'], ['favicon.svg', 'icon'], ['syntax/v1/worker.js', 'worker'],
    ['syntax/v1/manifest.json', JSON.stringify({ '/syntax/v1/worker.js': sha('worker') })],
  ]) await writeFile(join(dir, path), bytes);
  const manifest = await publishFixture(dir);
  const compressed = await readFile(join(dir, 'shell', manifest.build, 'app.js.gz'));
  assert.ok(compressed.length < app.length);
  assert.deepEqual(gunzipSync(compressed), app);
  assert.equal(manifest.files['/app.js'], sha(gunzipSync(compressed)));
});

test('shell readiness waits for the requested worker to activate and control the page', async () => {
  const moonbit = await readFile(new URL('../frontend/main/browser.mbt', import.meta.url), 'utf8');
  const declaration = moonbit.split('extern "js" fn prepare_offline_shell() -> Unit =')[1].split('\n///|')[0];
  const source = declaration.split('\n').filter(line => line.trimStart().startsWith('#|')).map(line => line.trimStart().slice(2)).join('\n');
  const previous = 'a'.repeat(64), expected = 'b'.repeat(64), timers = new Map();
  let nextTimer = 0, messages = 0;
  function worker(build) {
    return { state: 'activated', scriptURL: 'https://ourdocs.test/offline-worker.js?release=' + build,
      postMessage: (_, ports) => { messages++; queueMicrotask(() => ports[0].reply({ data: true })); } };
  }
  const old = worker(previous), next = worker(expected);
  const registration = { active: old, installing: next }, serviceWorker = { controller: old, register: async () => registration };
  const window = {};
  class Channel {
    constructor() { this.port1 = { close() {} }; this.port2 = { reply: event => this.port1.onmessage?.(event) }; }
  }
  runInNewContext('(' + source + ')()', {
    window, navigator: { serviceWorker }, crypto: { subtle: {} }, URL, AbortSignal, location: { href: 'https://ourdocs.test/' },
    document: { querySelector: () => ({ content: previous }), addEventListener() {} },
    fetch: async () => ({ ok: true, json: async () => ({ version: 3, build: expected }) }),
    MessageChannel: Channel, addEventListener() {}, setInterval() {},
    setTimeout: (callback, delay) => { timers.set(++nextTimer, { callback, delay }); return nextTimer; },
    clearTimeout: id => timers.delete(id),
  });
  const settle = () => new Promise(setImmediate);
  const poll = async () => {
    const timer = [...timers].find(([, timer]) => timer.delay === 250);
    assert.ok(timer, 'readiness continues polling during worker replacement');
    timers.delete(timer[0]); timer[1].callback(); await settle();
  };
  await settle();
  const state = window[Symbol.for('ourdocs.shell-update')];
  assert.equal(state.ready, '', 'the previous worker cannot acknowledge a new cached release');
  assert.equal(messages, 0);
  registration.active = next; registration.installing = null;
  await poll();
  assert.equal(state.ready, '', 'activation alone does not mean the current page is controlled');
  serviceWorker.controller = next;
  await poll();
  assert.equal(state.ready, expected);
  assert.equal(messages, 1);
  assert.equal(state.checking, false);
});

test('a reconnect during an in-flight shell check is retried after that check finishes', async () => {
  const moonbit = await readFile(new URL('../frontend/main/browser.mbt', import.meta.url), 'utf8');
  const source = moonbit.split('extern "js" fn prepare_offline_shell() -> Unit =')[1].split('\n///|')[0]
    .split('\n').filter(line => line.trimStart().startsWith('#|')).map(line => line.trimStart().slice(2)).join('\n');
  const previous = 'a'.repeat(64), expected = 'b'.repeat(64), events = new Map(), window = {};
  let release, requests = 0;
  const first = new Promise(resolve => { release = resolve; });
  const serviceWorker = { controller: null, register: async url => {
    const active = { state: 'activated', scriptURL: 'https://ourdocs.test' + url,
      postMessage: (_, ports) => queueMicrotask(() => ports[0].reply({ data: true })) };
    serviceWorker.controller = active;
    return { active };
  } };
  class Channel {
    constructor() { this.port1 = { close() {} }; this.port2 = { reply: event => this.port1.onmessage?.(event) }; }
  }
  const response = build => ({ ok: true, json: async () => ({ version: 3, build }) });
  runInNewContext('(' + source + ')()', {
    window, navigator: { serviceWorker }, crypto: { subtle: {} }, URL, AbortSignal, location: { href: 'https://ourdocs.test/' },
    document: { querySelector: () => ({ content: previous }), addEventListener() {} },
    fetch: async () => ++requests === 1 ? first : response(expected),
    MessageChannel: Channel, addEventListener: (name, callback) => events.set(name, callback),
    setInterval() {}, setTimeout: () => 1, clearTimeout() {},
  });
  events.get('online')(); events.get('online')();
  release(response(previous));
  await new Promise(setImmediate);
  assert.equal(requests, 2, 'coalesce wake events into one new manifest request');
  assert.equal(window[Symbol.for('ourdocs.shell-update')].ready, expected);
  assert.equal(window[Symbol.for('ourdocs.shell-update')].checking, false);
});

test('failed background registration only attempts a newer release', async () => {
  const moonbit = await readFile(new URL('../frontend/main/browser.mbt', import.meta.url), 'utf8');
  const source = moonbit.split('extern "js" fn prepare_offline_shell() -> Unit =')[1].split('\n///|')[0]
    .split('\n').filter(line => line.trimStart().startsWith('#|')).map(line => line.trimStart().slice(2)).join('\n');
  const previous = 'a'.repeat(64), next = 'b'.repeat(64), events = new Map(), window = {};
  let build = next, registrations = 0;
  const serviceWorker = { controller: null, register: async () => {
    registrations++;
    throw new Error('install failed');
  } };
  runInNewContext('(' + source + ')()', {
    window, navigator: { serviceWorker }, crypto: { subtle: {} }, URL, AbortSignal,
    location: { href: 'https://ourdocs.test/' },
    document: { querySelector: () => ({ content: previous }), addEventListener() {} },
    fetch: async () => ({ ok: true, json: async () => ({ version: 3, build }) }),
    addEventListener: (name, callback) => events.set(name, callback), setInterval() {},
  });
  const settle = () => new Promise(setImmediate);
  await settle();
  const state = window[Symbol.for('ourdocs.shell-update')];
  assert.equal(state.failed, next);
  assert.equal(state.ready, '');
  for (let check = 0; check < 5; check++) {
    events.get('online')();
    await settle();
  }
  assert.equal(registrations, 1);
  build = 'c'.repeat(64);
  events.get('online')();
  await settle();
  assert.equal(registrations, 2);
  assert.equal(state.failed, build);
});
