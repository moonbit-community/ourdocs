import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdir, mkdtemp, stat, writeFile } from 'node:fs/promises';
import { createServer, connect } from 'node:net';
import { delimiter, join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium } from 'playwright';
import { closeBrowser } from './browser-test-cleanup.mjs';

const root = resolve(import.meta.dirname, '..');
await mkdir(join(root, '.preview'), { recursive: true });
const directory = await mkdtemp(join(root, '.preview/preview-shutdown-'));
const probe = createServer();
probe.listen(0, '127.0.0.1');
await once(probe, 'listening');
const port = probe.address().port;
await new Promise(resolve => probe.close(resolve));
const origin = `http://127.0.0.1:${port}`;
const env = { ...process.env, OURDOCS_PREVIEW_DIR: directory, OURDOCS_DB: join(directory, 'data.sqlite'), OURDOCS_PORT: String(port), OURDOCS_ORIGIN: origin, OURDOCS_ASSETS: join(directory, 'public') };
const lock = join(directory, 'runner.json');
const children = [];
const logs = [];
let browser;

function start(command = process.execPath, args = ['scripts/preview.mjs'], overrides = {}) {
  const child = spawn(command, args, { cwd: root, env: { ...env, ...overrides }, detached: process.platform !== 'win32', stdio: ['ignore', 'pipe', 'pipe'] });
  let output = '';
  child.stdout.on('data', bytes => { output += bytes; });
  child.stderr.on('data', bytes => { output += bytes; });
  const ended = new Promise((resolve, reject) => {
    child.once('exit', (code, signal) => resolve({ code, signal }));
    child.once('error', reject);
  });
  ended.catch(() => {});
  const server = {
    child,
    get output() { return output; },
    async exit(timeoutMs = 2000) {
      let timer;
      try {
        return await Promise.race([ended, new Promise((_, reject) => {
          timer = setTimeout(() => reject(new Error(`Shutdown exceeded ${timeoutMs}ms:\n${output}`)), timeoutMs);
        })]);
      } finally { clearTimeout(timer); }
    },
  };
  children.push(server);
  logs.push(server);
  return server;
}

async function ready(server) {
  for (let i = 0; i < 600; i++) {
    assert.equal(server.child.exitCode, null, server.output);
    assert.equal(server.child.signalCode, null, server.output);
    try { if ((await fetch(origin + '/api/health', { signal: AbortSignal.timeout(200) })).ok) return; } catch {}
    await delay(100);
  }
  throw new Error('Preview startup timed out:\n' + server.output);
}

async function stop(server, signal, { group = false, runner = true } = {}) {
  const started = Date.now();
  // Group delivery exercises terminal Ctrl+C; PID delivery exercises forwarding.
  if (group && process.platform !== 'win32') process.kill(-server.child.pid, signal);
  else server.child.kill(signal);
  const result = await server.exit();
  // The async runtime restores the original signal after graceful cleanup.
  assert.ok(result.code === 0 || (!runner && result.signal === signal), JSON.stringify(result) + '\n' + server.output);
  assert.doesNotMatch(server.output, /terminating its remaining processes/);
  if (runner) await assert.rejects(stat(lock), { code: 'ENOENT' });
  await assert.rejects(fetch(origin + '/api/health', { signal: AbortSignal.timeout(300) }));
  console.log(`${runner ? 'Preview runner' : 'Native backend'} ${signal}${group ? ' (terminal group)' : ''}: ${Date.now() - started}ms`);
}

const saved = page => page.locator('[data-save-status="saved"]').waitFor({ state: 'attached' });
const connected = page => page.locator('[data-connection-status="connected"]').waitFor({ state: 'attached' });
async function content(page) {
  return page.evaluate(async () => (await (await fetch('/api/documents/welcome')).json()).content);
}

try {
  // Stop during the build too: no later seed/server may run or retain the lock.
  const bin = join(directory, 'bin');
  await mkdir(bin);
  const buildReady = join(directory, 'build-ready');
  await writeFile(join(bin, 'moon'), `#!/usr/bin/env node\nimport { writeFileSync } from 'node:fs';\nprocess.on('SIGINT', () => process.exit(0));\nwriteFileSync(${JSON.stringify(buildReady)}, 'ready');\nsetInterval(() => {}, 1000);\n`, { mode: 0o755 });
  const building = start(undefined, undefined, { PATH: bin + delimiter + process.env.PATH });
  for (let i = 0; ; i++) {
    try { await stat(buildReady); break; } catch (error) { if (error.code !== 'ENOENT') throw error; }
    assert.ok(i < 100, building.output);
    await delay(50);
  }
  await stop(building, 'SIGINT', { group: true });
  assert.doesNotMatch(building.output, /Preview URL:/);
  await assert.rejects(stat(env.OURDOCS_DB), { code: 'ENOENT' });

  const idle = start();
  await ready(idle);
  const pendingHttp = connect(port, '127.0.0.1');
  pendingHttp.on('error', () => {});
  await once(pendingHttp, 'connect');
  pendingHttp.write('GET /api/health HTTP/1.1\r\nHost: localhost\r\n');
  try { await stop(idle, 'SIGINT', { group: true }); }
  finally { pendingHttp.destroy(); }

  browser = await chromium.launch({ headless: true, ...(process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}), ...(process.env.PLAYWRIGHT_EXECUTABLE_PATH ? { executablePath: process.env.PLAYWRIGHT_EXECUTABLE_PATH } : {}) });
  const context = await browser.newContext();
  const page = await context.newPage();
  page.setDefaultTimeout(10000);
  let updates = 0;
  let acknowledgments = 0;
  page.on('websocket', socket => {
    socket.on('framesent', frame => { if (frame.payload[3] === 2) updates++; });
    socket.on('framereceived', frame => { if (frame.payload[3] === 3) acknowledgments++; });
  });

  const opened = start();
  await ready(opened);
  await page.goto(origin + '/documents/welcome');
  await page.getByLabel('Username or email', { exact: true }).fill('alice');
  await page.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  await connected(page);
  await saved(page);
  await stop(opened, 'SIGINT');

  const edited = start();
  await ready(edited);
  await page.reload();
  await connected(page);
  await saved(page);
  const before = await content(page);
  const text = 'Shutdown survives saved input 中文 ';
  await page.locator('.blocks-surface').click();
  await page.keyboard.press('ControlOrMeta+Home');
  await page.keyboard.insertText(text);
  await page.waitForFunction(text => document.querySelector('.blocks-surface').textContent.includes(text), text);
  await saved(page);
  const persisted = await content(page);
  assert.ok(persisted.revision > before.revision, 'The input must reach durable storage before shutdown.');
  assert.ok(updates > 0 && acknowledgments > 0, 'Exercise a real WebSocket update and durable acknowledgment.');
  await stop(edited, 'SIGINT', { group: true });

  // Direct backend signals ensure the runner's kill deadline cannot mask a
  // regression in MoonBack's graceful cancellation of collaboration handlers.
  const executable = join(root, '_build/native/release/build/ourdocs/backend/server/server.exe');
  for (const signal of ['SIGINT', 'SIGTERM']) {
    const native = start(executable, []);
    await ready(native);
    await page.reload();
    await connected(page);
    await saved(page);
    assert.ok((await page.locator('.blocks-surface').textContent()).includes(text));
    assert.deepEqual(await content(page), persisted, 'Restart preserves the document CRDT and saved revision.');
    await stop(native, signal, { runner: false });
  }
  console.log(`Preview shutdown acceptance passed. Evidence: ${directory}`);
} finally {
  for (const server of children) {
    if (server.child.exitCode !== null || server.child.signalCode !== null) continue;
    server.child.kill('SIGTERM');
    try { await server.exit(7000); }
    catch {
      if (process.platform !== 'win32') process.kill(-server.child.pid, 'SIGKILL');
      else server.child.kill('SIGKILL');
      await server.exit(2000);
    }
  }
  if (browser) await closeBrowser(browser);
  await writeFile(join(directory, 'server.log'), logs.map(server => server.output).join('\n'));
}
