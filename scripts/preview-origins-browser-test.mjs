import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdir, mkdtemp, writeFile } from 'node:fs/promises';
import { request } from 'node:http';
import { createServer } from 'node:net';
import { join, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium, webkit } from 'playwright';
import { closeBrowser, stopChildServer } from './browser-test-cleanup.mjs';

const root = resolve(import.meta.dirname, '..');
await mkdir(join(root, '.preview'), { recursive: true });
const directory = await mkdtemp(join(root, '.preview/preview-origins-'));
const probe = createServer();
probe.listen(0, '127.0.0.1');
await once(probe, 'listening');
const port = probe.address().port;
await new Promise(resolve => probe.close(resolve));
const loopback = `http://127.0.0.1:${port}`;
const localhost = `http://localhost:${port}`;
const executable = join(root, '_build/native/release/build/ourdocs/backend/server/server.exe');
const env = { ...process.env, OURDOCS_PREVIEW_DIR: directory, OURDOCS_DB: join(directory, 'data.sqlite'), OURDOCS_PORT: String(port), OURDOCS_ASSETS: join(directory, 'public'), OURDOCS_PREVIEW: '', OURDOCS_ORIGIN: loopback };
const children = [];
const errors = [];
let browser;
let assertions = 0;
function check(value, message) { assert.ok(value, message); assertions++; }

function start(command, args, overrides = {}) {
  const child = spawn(command, args, { cwd: root, env: { ...env, ...overrides }, stdio: ['ignore', 'pipe', 'pipe'] });
  let output = '';
  child.stdout.on('data', bytes => { output += bytes; });
  child.stderr.on('data', bytes => { output += bytes; });
  child.on('error', error => { output += error.stack; });
  const server = { child, get output() { return output; } };
  children.push(server);
  return server;
}

async function ready(server) {
  for (let i = 0; i < 600; i++) {
    assert.equal(server.child.exitCode, null, server.output);
    assert.equal(server.child.signalCode, null, server.output);
    try { if ((await fetch(loopback + '/api/health', { signal: AbortSignal.timeout(200) })).ok) return; } catch {}
    await delay(100);
  }
  throw new Error('Preview startup timed out:\n' + server.output);
}

async function handshake(origin, cookie, path = '/api/documents/welcome/sync?owner=alice') {
  return new Promise((resolve, reject) => {
    const req = request(loopback + path, { headers: {
      ...(origin === undefined ? {} : { Origin: origin }), ...(cookie ? { Cookie: cookie } : {}),
      Upgrade: 'websocket', Connection: 'Upgrade', 'Sec-WebSocket-Key': 'dGhlIHNhbXBsZSBub25jZQ==', 'Sec-WebSocket-Version': '13',
    } });
    req.on('response', res => { res.resume(); res.on('end', () => resolve(res.statusCode)); });
    req.on('upgrade', (res, socket) => { socket.destroy(); resolve(res.statusCode); });
    req.on('error', reject);
    req.setTimeout(5000, () => req.destroy(new Error('Handshake timed out')));
    req.end();
  });
}

const connected = page => page.locator('[data-connection-status="connected"]').waitFor({ state: 'attached' });
const saved = async page => { await connected(page); await page.locator('[data-save-status="saved"]').waitFor({ state: 'attached' }); };
const hasText = (page, text) => page.waitForFunction(text => document.querySelector('.blocks-surface')?.textContent.includes(text), text);
async function open(origin, username) {
  const context = await browser.newContext({ viewport: { width: 1440, height: 1000 } });
  if (process.env.OURDOCS_FORCE_FALLBACK === '1') await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
  const page = await context.newPage();
  page.setDefaultTimeout(20000);
  page.on('pageerror', error => errors.push(error.message));
  await page.goto(origin + '/documents/welcome');
  await page.getByLabel('Username or email', { exact: true }).fill(username);
  await page.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  await page.locator('.blocks-surface').waitFor();
  return page;
}
async function insert(page, text) {
  await page.locator('.blocks-surface').click();
  await page.keyboard.press('ControlOrMeta+Home');
  await page.keyboard.insertText(text);
  await hasText(page, text);
}

try {
  // Use the real runner to prepare a private database and shell assets.
  const prepare = start(process.execPath, ['scripts/preview.mjs', '--prepare']);
  const [prepared] = await once(prepare.child, 'exit');
  assert.equal(prepared, 0, prepare.output);
  const engine = process.env.OURDOCS_BROWSER || 'chromium';
  browser = await ({ chromium, webkit }[engine]).launch({ headless: true,
    ...(engine === 'chromium' && process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}),
    ...(process.env.PLAYWRIGHT_EXECUTABLE_PATH ? { executablePath: process.env.PLAYWRIGHT_EXECUTABLE_PATH } : {}),
  });

  const exact = start(executable, []);
  await ready(exact);
  const alice = await open(loopback, 'alice');
  await saved(alice);
  const charlie = await open(localhost, 'charlie');
  await charlie.locator('[data-connection-status="offline"]').waitFor({ state: 'attached' });
  check(await handshake(localhost) === 403, 'reproduce localhost rejection with the direct backend exact-origin policy');
  const pending = 'Localhost pending edit 中文 ';
  await insert(charlie, pending);
  await charlie.locator('[data-body-local-status="saved"]').waitFor({ state: 'attached' });
  check(!(await alice.locator('.blocks-surface').textContent()).includes(pending), 'the disconnected edit remains local before the preview fix is enabled');
  await charlie.screenshot({ path: join(directory, 'disconnected.png'), fullPage: true });
  console.log('Reproduced rejected localhost collaboration with a retained local draft.');
  await stopChildServer(exact.child);

  // Keep both pages and the unsynchronized replica alive while the real runner
  // enables its local policy. Recovery must not require navigation or a reload.
  let preview = start(process.execPath, ['scripts/preview.mjs']);
  await ready(preview);
  await saved(charlie);
  await saved(alice);
  await hasText(alice, pending);
  check(charlie.url() === localhost + '/documents/welcome', 'pending edits reconnect on the original localhost origin');
  await alice.locator('[data-presence-count="2"]').waitFor();
  await charlie.locator('[data-presence-count="2"]').waitFor();
  check(true, '127.0.0.1 and localhost peers share live presence after recovery');
  const reply = 'Loopback peer reply ';
  await insert(alice, reply);
  await saved(alice);
  await hasText(charlie, reply);
  check(true, 'edits synchronize in the other direction across local origins');
  console.log('The original localhost page recovered its edit; both local origins synchronize with live presence.');

  const cookies = await alice.context().cookies(loopback);
  const cookie = cookies.map(({ name, value }) => `${name}=${value}`).join('; ');
  for (const origin of [loopback, localhost]) {
    check(await handshake(origin, cookie) === 101, `${origin} upgrades an authenticated member`);
    check(await handshake(origin) === 401, `${origin} still requires authentication`);
    check(await handshake(origin, cookie, '/api/documents/architecture/sync?owner=alice') === 404, `${origin} still requires document membership`);
    check(await handshake(origin, cookie, '/api/documents/welcome/sync?owner=bob') === 401, `${origin} rejects an account mismatch`);
  }
  for (const origin of [undefined, 'null', 'https://untrusted.example', `http://localhost:${port === 65535 ? 4500 : port + 1}`, `https://localhost:${port}`, `http://localhost.evil:${port}`, `http://127.0.0.2:${port}`]) {
    check(await handshake(origin, cookie) === 403, `reject non-allowlisted origin ${origin}`);
  }
  console.log('Origin, session, account and document authorization checks passed.');

  await stopChildServer(preview.child);
  await charlie.locator('[data-connection-status="offline"]').waitFor({ state: 'attached' });
  const reconnectEdit = 'Retained during server restart ';
  await insert(charlie, reconnectEdit);
  await charlie.locator('[data-body-local-status="saved"]').waitFor({ state: 'attached' });
  preview = start(process.execPath, ['scripts/preview.mjs']);
  await ready(preview);
  await saved(charlie);
  await saved(alice);
  await hasText(alice, reconnectEdit);
  check(true, 'automatic reconnect resends edits made while the server is down');
  await charlie.reload();
  await saved(charlie);
  await hasText(charlie, pending);
  await hasText(charlie, reconnectEdit);
  check(true, 'both recovered edits survive a fresh localhost document load');
  await charlie.screenshot({ path: join(directory, 'connected.png'), fullPage: true });
  await stopChildServer(preview.child);

  const custom = start(executable, [], { OURDOCS_PREVIEW: '1', OURDOCS_ORIGIN: 'https://ourdocs.example' });
  await ready(custom);
  check(await handshake('https://ourdocs.example') === 401, 'the configured public origin reaches authentication');
  for (const origin of [loopback, localhost]) check(await handshake(origin, cookie) === 403, 'a custom public origin remains exact even with preview enabled');
  check(errors.length === 0, 'browser has no uncaught errors: ' + errors.join('; '));
  console.log(`Preview origin acceptance passed (${assertions} assertions). Evidence: ${directory}`);
} finally {
  for (const server of children) await stopChildServer(server.child);
  if (browser) await closeBrowser(browser);
  await writeFile(join(directory, 'server.log'), children.map(server => server.output).join('\n'));
}
