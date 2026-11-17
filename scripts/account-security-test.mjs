import assert from 'node:assert/strict';
import {spawn, spawnSync} from 'node:child_process';
import {mkdtemp, writeFile} from 'node:fs/promises';
import {resolve, join} from 'node:path';
import {stopChildServer} from './browser-test-cleanup.mjs';

const root = resolve(import.meta.dirname, '..');
const directory = await mkdtemp(join(root, '.preview/account-security-'));
const executable = join(root, '_build/native/release/build/ourdocs/backend/server/server.exe');
const port = Number(process.env.OURDOCS_ACCOUNT_SECURITY_PORT || 4549);
const base = 'http://127.0.0.1:' + port;
const env = {...process.env, OURDOCS_DB: join(directory, 'data.sqlite'), OURDOCS_ASSETS: join(root, '.preview/public'), OURDOCS_PORT: String(port), OURDOCS_ORIGIN: base, OURDOCS_MAIL_TRANSPORT: 'disabled'};
assert.equal(spawnSync(join(root, '_build/native/release/build/ourdocs/backend/seed/seed.exe'), [], {env, encoding: 'utf8'}).status, 0);
let server, log = '', checks = 0;
async function start(trusted) {
  server = spawn(executable, [], {env: {...env, OURDOCS_TRUST_PROXY: trusted ? '1' : '0'}, stdio: ['ignore', 'pipe', 'pipe']});
  for (const stream of [server.stdout, server.stderr]) stream.on('data', chunk => log += chunk);
  for (let i = 0; i < 100; i++) {
    if (server.exitCode !== null) throw Error(log);
    try { if ((await fetch(base + '/api/health')).ok) return; } catch {}
    await new Promise(done => setTimeout(done, 100));
  }
  throw Error('Security test server did not start.');
}
async function login(forwarded) {
  return fetch(base + '/api/login', {method: 'POST', headers: {'Content-Type': 'application/json', 'X-Ourdocs-Request': '1', 'X-Forwarded-For': forwarded}, body: JSON.stringify({username: 'missing-person', password: 'BadPassword123!'})});
}
const check = (response, expected) => { assert.equal(response.status, expected); checks++; };
try {
  await start(true);
  for (let i = 0; i < 30; i++) check(await login('198.51.100.1'), 401);
  check(await login('198.51.100.1'), 429);
  check(await login('198.51.100.2'), 401);
  for (let i = 1; i <= 3; i++) check(await login(`203.0.113.${i}, 198.51.100.1`), 429);
  check(await fetch(base + '/api/register', {method: 'POST', headers: {'X-Ourdocs-Request': '1'}}), 503);
  await stopChildServer(server);
  await start(false);
  for (let i = 1; i <= 30; i++) check(await login('198.51.100.' + i), 401);
  check(await login('203.0.113.1'), 429);
  console.log(`Account security passed (${checks} assertions): trusted proxy client isolation, spoof resistance, direct access limits, and disabled mail.`);
} finally {
  if (server) await stopChildServer(server);
  await writeFile(join(directory, 'server.log'), log);
}
