import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { createServer, request } from 'node:http';
import test from 'node:test';
import { closeBrowser, closeHttpServer, stopChildServer } from './browser-test-cleanup.mjs';

test('cleanup returns for an already-exited test server', { timeout: 3000 }, async () => {
  const child = spawn(process.execPath, ['-e', '']);
  await once(child, 'exit');
  await stopChildServer(child, 50);
});

test('cleanup escalates only its unresponsive child after the grace period', { timeout: 3000 }, async () => {
  const child = spawn(process.execPath, ['-e', "process.on('SIGTERM',()=>{});process.stdout.write('ready');setInterval(()=>{},1000)"]);
  try {
    await once(child.stdout, 'data');
    await stopChildServer(child, 50);
    assert.equal(child.signalCode, 'SIGKILL');
  } finally { if (child.exitCode === null && child.signalCode === null) child.kill('SIGKILL'); }
});

test('HTTP cleanup closes outstanding browser requests', { timeout: 3000 }, async () => {
  let accepted;
  const pending = new Promise(resolve => { accepted = resolve; });
  const server = createServer(() => accepted());
  server.listen(0, '127.0.0.1'); await once(server, 'listening');
  const client = request('http://127.0.0.1:' + server.address().port);
  client.on('error', () => {}); client.end();
  try { await pending; await closeHttpServer(server); assert.equal(server.listening, false); }
  finally { client.destroy(); server.closeAllConnections(); server.close(); }
});

test('browser cleanup reports a stuck close instead of hanging', async () => {
  await assert.rejects(closeBrowser({ close: () => new Promise(() => {}) }, 20), /Browser cleanup timed out/);
});
