import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { chromium } from 'playwright';

// Start a separate seeded app with:
// OURDOCS_PORT=15976 OURDOCS_PREVIEW_DIR=.preview/editor-stress node scripts/preview.mjs
// Then run this script from the repository root. REUSE keeps the same fixture IDs.
const origin = new URL(process.env.OURDOCS_STRESS_URL || 'http://127.0.0.1:15976');
assert.equal(origin.hostname, '127.0.0.1', 'Use an isolated local preview database');
const output = process.env.OURDOCS_STRESS_OUTPUT || '.preview/editor-stress';
const rate = Number(process.env.OURDOCS_STRESS_CPU || 1);
assert.ok(Number.isFinite(rate) && rate >= 1);
const repeats = Number(process.env.OURDOCS_STRESS_REPEATS || 3);
assert.ok(Number.isInteger(repeats) && repeats > 0 && repeats <= 250);
const cases = process.env.OURDOCS_STRESS_CASE?.split(',');
const profileAction = process.env.OURDOCS_STRESS_PROFILE;
const report = join(output, 'results-' + [rate + 'x', cases?.join('-'), profileAction].filter(Boolean).join('-') + '.json');
const headers = { 'X-Ourdocs-Request': '1' };
const requestId = () => randomBytes(16).toString('hex');

async function json(response, status = 200) {
  if (response.status() !== status) assert.equal(response.status(), status, await response.text());
  return response.json();
}

async function withinDeadline(label, run) {
  let timeout;
  try {
    const deadline = new Promise((_, reject) => {
      timeout = setTimeout(() => reject(new Error(label + ' took more than 30 seconds')), 30_000);
    });
    return await Promise.race([run(), deadline]);
  } finally {
    clearTimeout(timeout);
  }
}

async function importDocument(api, name, markdown) {
  const data = Buffer.from(markdown);
  const importer = '/api/spaces/product/import';
  const upload = { ...headers, 'X-Ourdocs-Filename': 'stress.md', 'Content-Type': 'application/octet-stream' };
  const { digest } = await json(await api.post(importer + '/preview', { headers: upload, data }));
  return json(await api.post(importer, {
    headers: { ...upload, 'X-Ourdocs-Title': name, 'X-Ourdocs-Import-Digest': digest, 'X-Ourdocs-Import-Request': requestId() },
    data,
  }), 201);
}

async function historyDocument(api, fixture) {
  const { id } = await importDocument(api, fixture.name, 'Benchmark fixture');
  const path = '/api/documents/' + id;
  const { content } = await json(await api.get(path));
  await json(await api.put(path + '/state', {
    data: { schema_version: fixture.schema, revision: content.revision, state: fixture.state },
  }));
  const { content: stored } = await json(await api.get(path));
  return { id, bytes: Buffer.from(stored.state, 'base64').length };
}

async function ready(page) {
  await page.locator('[data-connection-status="connected"][data-body-save-status="saved"]').waitFor({ state: 'attached' });
}

function stats(values) {
  const sorted = values.toSorted((a, b) => a - b);
  const pick = fraction => Math.round(sorted[Math.ceil(sorted.length * fraction) - 1]);
  return { n: values.length, p50: pick(.5), p95: pick(.95), max: pick(1) };
}

async function login(browser, username) {
  const context = await browser.newContext({
    baseURL: origin.href, extraHTTPHeaders: headers, viewport: { width: 1440, height: 940 },
    reducedMotion: 'reduce', serviceWorkers: 'block',
  });
  await json(await context.request.post('/api/login', { headers, data: { username, password: 'Ourdocs123!' } }));
  return context;
}

async function openDocument(context, id) {
  const page = await context.newPage();
  const cdp = await context.newCDPSession(page);
  await cdp.send('Emulation.setCPUThrottlingRate', { rate });
  await page.goto('/documents/' + id);
  await ready(page);
  return page;
}

async function checkPeers(id, alice, charlie) {
  const { content } = await json(await alice.request.get('/api/documents/' + id));
  const { id: peerId } = await historyDocument(alice.request, {
    name: 'Concurrent editing benchmark',
    schema: content.schema_version,
    state: content.state,
  });
  console.log('Collaboration fixture', peerId);
  const [author, peer] = await Promise.all([openDocument(alice, peerId), openDocument(charlie, peerId)]);
  const pages = [author, peer];
  const edits = [];
  const peerTimes = [];
  const verify = (page, { target, tag }) =>
    page.locator(`[data-block-id="${target}"]`).getByText(tag.trim()).waitFor();
  try {
    for (let iteration = 0; iteration < repeats; iteration++) {
      // Use fresh paragraphs so a wrapped line cannot split an earlier marker.
      const pair = pages.map((_, index) => ({
        target: 'stress-paragraph-' + (2 * iteration + index),
        tag: ' [author-' + index + '-edit-' + iteration + ']',
      }));
      await Promise.all(pages.map(async (page, index) => {
        await page.locator(`[data-block-id="${pair[index].target}"]`).click();
        await page.keyboard.press('End');
      }));
      await Promise.all(pages.map(async (page, index) => {
        const edit = pair[index];
        const start = performance.now();
        await page.keyboard.insertText(edit.tag);
        await verify(pages[1 - index], edit);
        peerTimes.push(performance.now() - start);
      }));
      edits.push(...pair);
      await Promise.all(pages.map(ready));
    }
    // A fresh browser context has neither the original DOM nor its draft.
    const fresh = await login(browser, 'charlie');
    try {
      const reloaded = await openDocument(fresh, peerId);
      for (const edit of edits) await verify(reloaded, edit);
    } finally {
      await fresh.close();
    }
    return { id: peerId, remoteEdit: stats(peerTimes), persistedEdits: edits.length };
  } finally {
    await Promise.all(pages.map(page => page.close()));
  }
}

const browser = await chromium.launch();
await mkdir(output, { recursive: true });
const results = {};
let docs;
try {
  const context = await login(browser, 'alice');
  const api = context.request;
  if (process.env.OURDOCS_STRESS_REUSE === '1') {
    docs = JSON.parse(await readFile(join(output, 'fixtures.json'), 'utf8'));
  } else {
    const generated = spawnSync('moon', ['run', '--release', '--target', 'native', 'editor/stress_fixture'], {
      encoding: 'utf8', maxBuffer: 8 * 1024 * 1024,
    });
    assert.equal(generated.status, 0, generated.stderr);
    const [clean, history] = generated.stdout.trim().split('\n').map(line => JSON.parse(line));
    const small = await importDocument(api, 'Short benchmark', '# Short benchmark\n\nComment target for the benchmark\n\nEnd.');
    const heading = '# Rich block benchmark\n\nComment target for the benchmark';
    const mixedMarkdown = [heading];
    const tableMarkdown = [heading];
    const codeMarkdown = [heading];
    for (let index = 0; index < 12; index++) {
      const table = [
        '| Result | Status | First check | Second check |',
        '| --- | --- | --- | --- |',
        ...Array.from({ length: 16 }, (_, row) => '| Result ' + row + ' | Review | Ready | Pending |'),
      ].join('\n');
      const code = [
        '~~~javascript',
        ...Array.from({ length: 55 }, (_, line) => 'const result' + line + ' = Math.max(' + line + ', 5);'),
        '~~~',
      ].join('\n');
      mixedMarkdown.push('## Section ' + index, '> Reference notes for the release review.', table, code);
      tableMarkdown.push(table);
      codeMarkdown.push(code);
    }
    const mixed = await importDocument(api, 'Rich block benchmark', mixedMarkdown.join('\n\n'));
    const tables = await importDocument(api, 'Table benchmark', tableMarkdown.join('\n\n'));
    const code = await importDocument(api, 'Code block benchmark', codeMarkdown.join('\n\n'));
    docs = {
      small, clean: await historyDocument(api, clean), history: await historyDocument(api, history),
      dense: await historyDocument(api, history), mixed, tables, code,
    };
    for (const [index, target] of history.anchors.entries()) {
      await json(await api.post('/api/documents/' + docs.dense.id + '/comments', {
        data: { request_id: requestId(), target, text: 'Synthetic anchored comment ' + index },
      }), 201);
    }
    const { anchors } = await json(await api.get('/api/documents/' + docs.dense.id + '/comments?anchors=1&summary=1'));
    assert.equal(anchors.length, history.anchors.length);
    await writeFile(join(output, 'fixtures.json'), JSON.stringify(docs, null, 2));
  }
  console.log('Fixtures', Object.fromEntries(Object.entries(docs).map(([key, { id, bytes }]) => [key, { id, bytes }])));
  if (cases) for (const name of cases) assert.ok(docs[name], 'Unknown fixture ' + name);

  for (const [name, { id }] of Object.entries(docs)) {
    if (cases && !cases.includes(name)) continue;
    const page = await context.newPage();
    const cdp = await context.newCDPSession(page);
    if (profileAction) await cdp.send('Profiler.enable');
    await cdp.send('Emulation.setCPUThrottlingRate', { rate });
    await page.addInitScript(() => {
      window.stressLongTasks = [];
      new PerformanceObserver(list => window.stressLongTasks.push(...list.getEntries().map(entry => [entry.startTime, entry.duration])))
        .observe({ type: 'longtask', buffered: true });
      document.addEventListener('input', event => {
        if (!event.target.matches('.comment-composer textarea') || !window.stressInputFrames) return;
        const start = performance.now();
        requestAnimationFrame(() => window.stressInputFrames?.push(performance.now() - start));
      }, { capture: true });
    });
    const surface = page.locator('.blocks-surface');
    const path = '/documents/' + id;
    const panel = page.locator('.comments-dialog[open]');
    const target = surface.getByText('Comment target for the benchmark', { exact: true });
    const timings = {};
    async function record(action, perform) {
      if (profileAction === action) await cdp.send('Profiler.start');
      const started = performance.now();
      await withinDeadline(name + '/' + action, perform);
      const times = timings[action] ||= [];
      times.push(performance.now() - started);
      if (profileAction === action) {
        const { profile } = await cdp.send('Profiler.stop');
        await writeFile(join(output, name + '-' + action + '-' + times.length + '.cpuprofile'), JSON.stringify(profile));
      }
    }
    try {
      await record('open', async () => {
        await page.goto(path);
        await target.waitFor();
        await ready(page);
      });
      const body = await surface.evaluate(el => ({
        blocks: el.querySelectorAll('[data-block-id]').length,
        text: [...el.querySelectorAll('[data-block-id]')].map(block => block.textContent).join('\n'),
      }));
      const digest = createHash('sha256').update(body.text).digest('hex');
      if (results.clean && ['history', 'dense'].includes(name)) {
        assert.equal(digest, results.clean.digest, 'The history and clean fixtures have identical visible text');
      }
      const frame = () => withinDeadline(name + '/frame', () =>
        page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))));
      for (let iteration = 0; iteration < repeats; iteration++) {
        await target.click();
        await page.keyboard.press('Home');
        await page.keyboard.press('Shift+End');
        await record('commentOpen', async () => {
          await page.getByRole('button', { name: 'Comment on selection' }).click();
          await panel.getByRole('textbox', { name: 'Comment', exact: true }).waitFor();
          await frame();
        });
        const comment = panel.getByRole('textbox', { name: 'Comment', exact: true });
        await comment.fill('');
        await page.evaluate(() => { window.stressInputFrames = []; });
        await comment.focus();
        for (const key of 'timing') {
          await page.keyboard.press(key);
          await frame();
        }
        assert.equal(await comment.inputValue(), 'timing');
        const inputSamples = await page.evaluate(() => {
          const samples = window.stressInputFrames;
          window.stressInputFrames = null;
          return samples;
        });
        assert.equal(inputSamples.length, 'timing'.length);
        (timings.commentInputFrame ||= []).push(...inputSamples);
        await record('panelSwitch', async () => {
          await panel.getByRole('button', { name: 'Outline', exact: true }).click();
          await page.getByRole('navigation', { name: 'Document outline' }).waitFor();
          await panel.getByRole('button', { name: 'Comments', exact: true }).click();
          await comment.waitFor();
          await frame();
        });
        await comment.fill('');
        await page.keyboard.press('Escape');
        await panel.waitFor({ state: 'hidden' });
        await target.click();
        await page.keyboard.press('End');
        const edit = ' stress-input-' + iteration;
        await record('bodyEdit', async () => {
          await page.keyboard.insertText(edit);
          await surface.getByText('Comment target for the benchmark' + edit, { exact: true }).waitFor();
          await frame();
        });
        await record('undo', async () => {
          await page.keyboard.press('ControlOrMeta+z');
          await target.waitFor();
          await frame();
        });
        await ready(page);
      }
      const longTasks = await page.evaluate(() => window.stressLongTasks.map(([, duration]) => Math.round(duration)));
      results[name] = { id, blocks: body.blocks, digest, longTasks, ...Object.fromEntries(Object.entries(timings).map(([action, values]) => [action, stats(values)])) };
      console.log(name, JSON.stringify(results[name]));
      await writeFile(report, JSON.stringify(results, null, 2));
    } finally {
      await page.close();
    }
  }
  if (!profileAction && process.env.OURDOCS_STRESS_SKIP_PEERS !== '1') {
    const charlie = await login(browser, 'charlie');
    for (const name of ['clean', 'history']) {
      if (!results[name]) continue;
      results[name].peers = await checkPeers(docs[name].id, context, charlie);
      console.log(name + ' peers', JSON.stringify(results[name].peers));
      await writeFile(report, JSON.stringify(results, null, 2));
    }
  }
} finally {
  await browser.close();
}
