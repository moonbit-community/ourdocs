import assert from 'node:assert/strict';
import { appendFile, mkdir, mkdtemp, readFile, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { parseArgs } from 'node:util';
import { chromium } from 'playwright';
import { testPng } from './image-test-fixtures.mjs';

const { values: options } = parseArgs({
  options: {
    seed: { type: 'string', default: ['23'], multiple: true },
    rounds: { type: 'string', default: '8' },
    scale: { type: 'string', default: '1' },
    'fixture-html': { type: 'string' },
    'app-url': { type: 'string' },
    'settle-every': { type: 'string', default: '0' },
    'enter-budget-ms': { type: 'string' },
    'strict-growth': { type: 'boolean' },
    profile: { type: 'boolean' },
  },
});
const seeds = options.seed.map(Number);
const rounds = Number(options.rounds);
const scale = Number(options.scale);
const settleEvery = Number(options['settle-every']);
const enterBudgetMs = options['enter-budget-ms'] === undefined ? null : Number(options['enter-budget-ms']);
assert.ok(seeds.every(seed => Number.isInteger(seed) && seed > 0 && seed <= 0xffffffff), 'Seed must be a nonzero unsigned 32-bit integer');
assert.ok(Number.isInteger(rounds) && rounds >= 1 && rounds <= 100, 'Rounds must be between 1 and 100');
assert.ok(Number.isInteger(scale) && scale >= 1 && scale <= 4, 'Fixture scale must be between 1 and 4');
assert.ok(Number.isInteger(settleEvery) && settleEvery >= 0 && settleEvery <= rounds, 'Settle interval must be between 0 and the number of rounds');
assert.ok(enterBudgetMs === null || (Number.isFinite(enterBudgetMs) && enterBudgetMs >= 16), 'Enter budget must be at least 16 ms');
const fallback = process.env.OURDOCS_EDITOR_POLYFILL === '1';
const origin = new URL(options['app-url'] || process.env.OURDOCS_EDITOR_URL || 'http://127.0.0.1:4501');
assert.equal(origin.hostname, '127.0.0.1', 'Use a dedicated local preview for the edit history test');
const app = Boolean(options['app-url']);
const imageSource = app ? 'data:image/png;base64,' + testPng().toString('base64') : '';
const customHtml = options['fixture-html'] ? await readFile(options['fixture-html'], 'utf8') : '';
const root = resolve('.preview');
await mkdir(root, { recursive: true });
const output = await mkdtemp(join(root, 'editor-history-'));
console.log('Editor history results: ' + output);

const stepLimitMs = 8000;
const growthBudgetMs = 200;
const growthRatio = 4;
const server = await chromium.launchServer({
  ...(process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
  host: '127.0.0.1',
  timeout: stepLimitMs,
});
let interrupted = false;
const stop = () => {
  interrupted = true;
  void server.kill().catch(() => {});
};
process.once('SIGINT', stop);
process.once('SIGTERM', stop);
let activeStep = 'connect';
const deadline = async (label, action) => {
  activeStep = label;
  if (interrupted) throw new Error('Editor history test interrupted');
  let timer;
  try {
    return await Promise.race([
      action(),
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error(`Timed out after ${stepLimitMs} ms: ${label}`)), stepLimitMs);
      }),
    ]);
  } finally {
    clearTimeout(timer);
  }
};

function random(seed) {
  return bound => {
    seed ^= seed << 13;
    seed ^= seed >>> 17;
    seed ^= seed << 5;
    return (seed >>> 0) % bound;
  };
}

function fixture(next, seed, round) {
  const marker = `Fixture ${seed} / ${round}`;
  const count = [12, 36, 54][next(3)] * scale;
  const html = [`<h2>${marker}</h2>`];
  let images = 0;
  for (let section = 0; section < count; section++) {
    const content = `<strong>Item ${section}</strong> <s>draft</s> <a href="https://example.org">link</a> <code>let x = 1</code>`;
    switch (next(4)) {
      case 0: html.push(`<blockquote><p>${content}</p></blockquote>`); break;
      case 1: html.push(`<ul><li>${content}<ol><li>child</li><li>文档 😀</li></ol></li><li>tail</li></ul>`); break;
      case 2: html.push(`<p>${content}<br>continued</p><h3>Section ${section}</h3>`); break;
      default: html.push(`<p>${content}</p>`);
    }
    if (imageSource && section < 3) {
      html.push(`<p><img src="${imageSource}" alt="Fixture image ${section}"></p>`);
      images++;
    }
  }
  return { html: html.join('') + '<p>End of fixture</p>', marker, images };
}

const journal = (file, row) => appendFile(file, JSON.stringify(row) + '\n');
const median = values => [...values].sort((a, b) => a - b)[Math.floor(values.length / 2)];

async function editor(browser) {
  const context = await browser.newContext({
    viewport: { width: 1440, height: 1000 },
    reducedMotion: 'reduce',
    permissions: ['clipboard-read', 'clipboard-write'],
  });
  if (fallback) await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
  const page = await context.newPage();
  await page.addInitScript(() => {
    window.editorHistoryTasks = [];
    new PerformanceObserver(list => {
      for (const entry of list.getEntries()) {
        window.editorHistoryTasks.push([entry.startTime, entry.duration]);
      }
    }).observe({ type: 'longtask' });
    window.editorHistoryEnter = null;
    if (PerformanceObserver.supportedEntryTypes.includes('event')) {
      new PerformanceObserver(list => {
        const sample = window.editorHistoryEnter;
        if (sample?.start === undefined) return;
        for (const entry of list.getEntries()) {
          if (entry.name === 'keydown' && Math.abs(entry.startTime - sample.start) < 1) {
            const input = entry.processingStart - entry.startTime;
            const processing = entry.processingEnd - entry.processingStart;
            sample.event = {
              nextPaintMs: entry.duration,
              inputDelayMs: Math.round(input),
              processingMs: Math.round(processing),
              presentationDelayMs: Math.round(Math.max(0, entry.duration - input - processing)),
            };
          }
        }
      }).observe({ type: 'event', durationThreshold: 16 });
    }
    window.addEventListener('keydown', event => {
      const sample = window.editorHistoryEnter;
      if (!sample || event.key !== 'Enter' || !event.isTrusted || sample.start !== undefined) return;
      sample.start = event.timeStamp;
      const surface = document.getElementById(sample.surface);
      function waitForNewLine() {
        if (window.editorHistoryEnter !== sample || !surface?.isConnected) return;
        if (surface.querySelectorAll('[data-block-id]').length === 2) {
          sample.lineFrameMs = Math.round(performance.now() - sample.start);
          requestAnimationFrame(() => sample.finish(Math.round(performance.now() - sample.start)));
        } else {
          requestAnimationFrame(waitForNewLine);
        }
      }
      requestAnimationFrame(waitForNewLine);
    }, { capture: true });
  });
  if (app) await page.addInitScript(() => {
    window.editorHistoryDisconnects = [];
    window.editorHistoryPackets = [];
    const packet = (direction, data) => {
      const bytes = data instanceof ArrayBuffer ? new Uint8Array(data) : data;
      if (bytes instanceof Uint8Array && bytes.byteLength >= 4 && bytes[0] === 79 && bytes[1] === 68 && bytes[3] <= 4) {
        window.editorHistoryPackets.push({ direction, kind: bytes[3], bytes: bytes.byteLength });
      }
    };
    window.WebSocket = class extends WebSocket {
      constructor(...args) {
        super(...args);
        this.addEventListener('message', event => packet('receive', event.data));
        this.addEventListener('close', event => window.editorHistoryDisconnects.push({
          code: event.code, reason: event.reason,
        }));
      }
      send(data) {
        packet('send', data);
        super.send(data);
      }
    };
  });
  page.setDefaultTimeout(stepLimitMs);
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  let path;
  if (app) {
    const headers = { 'X-Ourdocs-Request': '1', Origin: origin.origin };
    const login = await context.request.post(new URL('/api/login', origin).href, {
      headers, data: { username: 'alice', password: 'Ourdocs123!' },
    });
    assert.equal(login.status(), 200, 'Preview sign-in');
    const created = await context.request.post(new URL('/api/spaces/product/documents', origin).href, {
      headers, data: { request_id: crypto.randomUUID().replaceAll('-', ''), title: 'Editor history test' },
    });
    assert.equal(created.status(), 201, 'Create an isolated test document');
    path = '/documents/' + (await created.json()).id;
    await page.goto(new URL(path, origin).href);
    await page.locator('[data-connection-status="connected"]').waitFor({ state: 'attached' });
  } else {
    await page.goto(origin.href);
  }
  const surface = page.locator(app ? '.blocks-surface' : '[data-editor-panel="editor.left"] .blocks-surface');
  await surface.waitFor();
  await surface.focus();
  const frames = () => page.evaluate(() => new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done))));
  const state = () => surface.evaluate(el => {
    const { state } = document[Symbol.for('ourdocs.blocks.input.v1')].entries.get(el.id);
    return {
      text: state.text,
      leaves: state.leaves,
      images: el.querySelectorAll('[data-image-attachment]').length,
      firstTag: el.querySelector('[data-block-id]')?.localName,
    };
  });
  const press = keys => page.keyboard.press(keys);
  const armEnter = () => surface.evaluate(el => {
    const sample = { surface: el.id };
    sample.rendered = new Promise(resolve => { sample.finish = resolve; });
    window.editorHistoryEnter = sample;
  });
  const readEnter = () => page.evaluate(async () => {
    const sample = window.editorHistoryEnter;
    const afterRenderMs = await sample.rendered;
    window.editorHistoryEnter = null;
    return { ...sample.event, lineFrameMs: sample.lineFrameMs, afterRenderMs };
  });
  const selectTail = async (length = 0) => {
    await press('ControlOrMeta+End');
    for (let character = 0; character < length; character++) {
      await press('Shift+ArrowLeft');
    }
    await frames();
  };
  const clear = async () => {
    if ((await state()).text === '') return;
    await surface.focus();
    await press('ControlOrMeta+a');
    await press('Backspace');
  };
  await clear();
  await frames();
  assert.equal((await state()).text, '', 'Start with an empty body');
  const longTasks = () => page.evaluate(() => {
    const tasks = window.editorHistoryTasks.splice(0);
    return Math.round(Math.max(0, ...tasks.map(task => task[1])));
  });
  const verifySync = async (expected, reload) => {
    if (app) {
      const terminal = await page.waitForFunction(() => {
        const indicator = document.querySelector('[data-body-save-status]');
        const status = indicator?.dataset.bodySaveStatus;
        if (status === 'error' || (status === 'saved' && indicator.dataset.connectionStatus === 'connected')) {
          return { status, disconnects: window.editorHistoryDisconnects };
        }
      });
      const { status, disconnects } = await terminal.jsonValue();
      if (status !== 'saved') {
        const diagnostics = await page.evaluate(() => ({
          connection: document.querySelector('[data-connection-status]')?.dataset.connectionStatus,
          tooltip: document.querySelector('[data-save-status]')?.dataset.tooltip,
          disconnects: window.editorHistoryDisconnects,
          packets: window.editorHistoryPackets.slice(-10),
        }));
        throw new Error('Save failure: ' + JSON.stringify(diagnostics));
      }
      const response = await context.request.get(new URL('/api' + path, origin).href);
      assert.ok(response.ok(), 'Read saved document');
      const { content } = await response.json();
      if (reload) {
        await page.reload();
        await surface.waitFor();
        assert.deepEqual((await state()).leaves, expected.leaves, 'Reload retains the saved body');
      }
      return { revision: content.revision, stateBytes: Buffer.from(content.state, 'base64').length, disconnects };
    }
    await page.waitForFunction(() => {
      const models = [...document.querySelectorAll('[data-editor-panel] .panel-footer pre')];
      return models.length === 2 && models[0].textContent === models[1].textContent;
    });
  };
  return { context, page, frames, state, selectTail, press, clear, errors, longTasks, verifySync, armEnter, readEnter };
}

async function runSeed(browser, seed) {
  const mode = fallback ? 'fallback' : 'native';
  const log = join(output, `seed-${seed}-${mode}.jsonl`);
  await journal(log, { seed, mode, rounds, scale, settleEvery, app, options });
  const input = await deadline(`seed ${seed}: open editor`, () => editor(browser));
  const { context, page, frames, state, selectTail, press, clear, errors, longTasks, verifySync, armEnter, readEnter } = input;
  const next = random(seed);
  const probeTimes = [];
  const enterTimes = [];
  const headingTimes = [];
  const currentState = () => deadline('read the current editor state', state);
  let step = 0;
  let round = 0;
  const profile = options.profile ? await context.newCDPSession(page) : null;
  const profilePath = join(output, `seed-${seed}-${mode}-last-round.cpuprofile`);
  if (profile) {
    await deadline('start CPU profile', async () => {
      await profile.send('Profiler.enable');
      await profile.send('Profiler.start');
    });
  }

  async function action(name, edit, verify, measureEnter = false) {
    const current = ++step;
    const label = `seed ${seed}, round ${round}, step ${current}: ${name}`;
    await journal(log, { seed, round, step: current, action: name, status: 'started' });
    let elapsed;
    try {
      const { document: snapshot, longestTask, timing } = await deadline(label, async () => {
        await longTasks();
        if (measureEnter) await armEnter();
        const start = performance.now();
        await edit();
        await frames();
        elapsed = Math.round(performance.now() - start);
        const document = await state();
        verify?.(document);
        assert.equal(errors.length, 0, errors.join('\n'));
        return { document, longestTask: await longTasks(), timing: measureEnter ? await readEnter() : undefined };
      });
      await journal(log, { seed, round, step: current, action: name, ms: elapsed, longestTask, timing, leaves: snapshot.leaves.length, chars: snapshot.text.length, images: snapshot.images });
      if (timing) enterTimes.push({ round, ...timing });
      return { snapshot, elapsed };
    } catch (error) {
      await journal(log, { seed, round, step: current, action: name, status: 'failed', error: error.message });
      throw new Error(label, { cause: error });
    }
  }

  const clearBody = name => action(name, clear, snapshot => {
    assert.equal(snapshot.text, '');
    assert.equal(snapshot.leaves.length, 1);
    assert.equal(snapshot.images, 0);
  });
  const append = async (name, value) => {
    const { text } = await currentState();
    await deadline('place caret at end', () => selectTail());
    return action(name, () => page.keyboard.insertText(value), snapshot => assert.equal(snapshot.text, text + value));
  };
  async function probe() {
    const emptied = await clearBody('probe: clear');
    if (/^h[1-4]$/.test(emptied.snapshot.firstTag)) {
      const heading = await action('probe: exit empty heading', () => press('Enter'), snapshot => {
        assert.equal(snapshot.text, '');
        assert.equal(snapshot.firstTag, 'p');
      });
      headingTimes.push(heading.elapsed);
    }
    const typed = await append('probe: type', 'Latency probe');
    const whenEnter = await action('probe: Enter', () => press('Enter'), snapshot => {
      assert.equal(snapshot.text, 'Latency probe\n');
      assert.equal(snapshot.leaves.length, 2);
    }, true);
    const undo = await action('probe: undo', () => press('ControlOrMeta+z'), snapshot => assert.equal(snapshot.text, 'Latency probe'));
    const cleared = await clearBody('probe: clear one line');
    probeTimes.push({ clear: cleared.elapsed, typed: typed.elapsed, enter: whenEnter.elapsed, undo: undo.elapsed });
  }

  for (let sample = 0; sample < 3; sample++) await probe();
  for (round = 1; round <= rounds; round++) {
    const generated = fixture(next, seed, round);
    const html = customHtml || generated.html;
    await deadline('write rich clipboard', () => page.evaluate(html =>
      navigator.clipboard.write([new ClipboardItem({ 'text/html': new Blob([html], { type: 'text/html' }) })]), html));
    await clearBody('clear before rich paste');
    await action('paste external HTML', () => press('ControlOrMeta+v'), snapshot => {
      if (customHtml) {
        assert.ok(snapshot.leaves.length > 1 || snapshot.text.length > 0, 'The HTML fixture imports content');
      } else {
        assert.ok(snapshot.text.startsWith(generated.marker));
        assert.ok(snapshot.text.endsWith('End of fixture'));
        assert.equal(snapshot.images, generated.images);
      }
    });
    for (let edit = 0; edit < 4; edit++) {
      switch (next(app ? 6 : 7)) {
        case 0:
          await append('type', ` input ${round}-${edit}`);
          break;
        case 1: {
          const { text } = await currentState();
          await deadline('select last character', () => selectTail(1));
          await action('delete character', () => press('Backspace'), snapshot => assert.equal(snapshot.text, text.slice(0, -1)));
          break;
        }
        case 2: {
          const { text } = await currentState();
          await deadline('select text for formatting', () => selectTail(4));
          await action('toggle bold', () => press('ControlOrMeta+b'), snapshot => assert.equal(snapshot.text, text));
          break;
        }
        case 3: {
          const { text } = await currentState();
          await deadline('select a suffix', () => selectTail(5));
          await action('copy selection', () => press('ControlOrMeta+c'), snapshot => assert.equal(snapshot.text, text));
          await deadline('verify copied text', async () => {
            assert.ok((await page.evaluate(() => navigator.clipboard.readText())).trim());
          });
          await deadline('place caret for re-paste', () => selectTail());
          await action('paste copied selection', () => press('ControlOrMeta+v'), snapshot => assert.ok(snapshot.text.length > text.length));
          break;
        }
        case 4: {
          const { text } = await currentState();
          const cutAt = text.length - 3;
          await deadline('select text to cut', () => selectTail(3));
          await action('cut selection', () => press('ControlOrMeta+x'), snapshot => assert.equal(snapshot.text, text.slice(0, cutAt)));
          await action('undo cut', () => press('ControlOrMeta+z'), snapshot => assert.equal(snapshot.text, text));
          break;
        }
        case 5: {
          const { text } = await currentState();
          await deadline('place caret for line break', () => selectTail());
          await action('Enter and type', async () => {
            await press('Enter');
            await page.keyboard.insertText('additional line');
          }, snapshot => assert.equal(snapshot.text, text + '\nadditional line'));
          break;
        }
        default: {
          const { text } = await currentState();
          await deadline('select the complete body', () => press('ControlOrMeta+a'));
          await action('copy the complete body', () => press('ControlOrMeta+c'), snapshot => assert.equal(snapshot.text, text));
          await clearBody('clear before copying back');
          await action('paste the copied body', () => press('ControlOrMeta+v'), snapshot => assert.equal(snapshot.text, text));
        }
      }
    }
    await probe();
    if (settleEvery && round % settleEvery === 0) {
      const durable = await deadline(`seed ${seed}, round ${round}: wait for synchronization`, async () => verifySync(await state(), false));
      await journal(log, { seed, round, durable });
    }
    if (profile) {
      await deadline('checkpoint CPU profile', async () => {
        const { profile: data } = await profile.send('Profiler.stop');
        await writeFile(profilePath, JSON.stringify(data));
        await profile.send('Profiler.start');
      });
    }
  }
  const summarize = (operation, times) => {
    const fresh = median(times.slice(0, 3));
    const aged = median(times.slice(-3));
    return { operation, fresh, aged, overBudget: aged >= growthBudgetMs && aged >= fresh * growthRatio };
  };
  const growth = Object.keys(probeTimes[0]).map(operation => summarize(operation, probeTimes.map(sample => sample[operation])));
  if (headingTimes.length >= 6) growth.push(summarize('exit empty heading', headingTimes));
  const enterOverBudget = enterBudgetMs === null ? [] : enterTimes.filter(sample =>
    Math.max(sample.lineFrameMs, sample.nextPaintMs ?? sample.afterRenderMs) > enterBudgetMs);
  await journal(log, { seed, mode, rounds, growth, stepLimitMs, growthBudgetMs, growthRatio, enterBudgetMs, enterOverBudget });
  if (enterOverBudget.length) {
    console.warn(`Seed ${seed}: ${enterOverBudget.length} Enter probes exceeded ${enterBudgetMs} ms. See ${log}`);
    process.exitCode = 1;
  }
  await append('write final save marker', `Saved seed ${seed}`);
  const durable = await deadline(`seed ${seed}: verify final document sync`, async () => verifySync(await state(), true));
  if (durable) await journal(log, { seed, round: 'final', durable });
  if (profile) {
    await deadline('stop CPU profile', () => profile.send('Profiler.stop'));
  }
  await deadline('close test context', () => context.close());
  console.log(`Seed ${seed} (${mode}): ${step} actions, probes ${growth.map(p => `${p.operation} ${p.fresh}→${p.aged} ms`).join(', ')}`);
  if (growth.some(sample => sample.overBudget)) {
    console.warn(`Seed ${seed}: latency grew beyond the history budget. See ${log}`);
    if (options['strict-growth']) process.exitCode = 1;
  }
}

try {
  const browser = await deadline('connect browser', () => chromium.connect(server.wsEndpoint(), { timeout: stepLimitMs }));
  for (const seed of seeds) {
    await runSeed(browser, seed);
  }
} catch (error) {
  await writeFile(join(output, 'failure.txt'), `Stopped at ${activeStep}\n${error.stack}\n${error.cause?.stack || ''}\n`);
  console.error('Editor history test stopped at ' + activeStep);
  throw error;
} finally {
  process.off('SIGINT', stop);
  process.off('SIGTERM', stop);
  await server.kill();
}
