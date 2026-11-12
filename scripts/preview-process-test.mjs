import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { once } from 'node:events';
import { connect } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import test from 'node:test';
import { previewProcesses } from './preview-process.mjs';

async function fixture(t, options = {}) {
  const directory = await mkdtemp(join(tmpdir(), 'ourdocs-preview-process-'));
  const ready = join(directory, 'ready');
  const processes = previewProcesses({ cwd: directory, env: { ...process.env, READY: ready }, ...options });
  let running;
  t.after(async () => {
    processes.stop('SIGTERM');
    processes.stop('SIGTERM');
    await running;
    await rm(directory, { recursive: true, force: true });
  });
  return {
    processes,
    run(code) {
      // Observe failures immediately, including when teardown interrupts a child.
      running = processes.run(process.execPath, ['-e', code]).then(() => null, error => error);
      return running;
    },
    async ready() {
      for (let i = 0; i < 200; i++) {
        try { return JSON.parse(await readFile(ready, 'utf8')); }
        catch (error) { if (error.code !== 'ENOENT') throw error; }
        await delay(10);
      }
      throw new Error('Child did not become ready.');
    },
  };
}

test('preview forwards a signal once and lets its child clean up', { timeout: 5000 }, async t => {
  let escalations = 0;
  const f = await fixture(t, { graceMs: 1000, onEscalate: () => escalations++ });
  const running = f.run(`
    const fs = require('node:fs');
    process.on('SIGINT', () => process.exit(0));
    fs.writeFileSync(process.env.READY, JSON.stringify(process.pid));
    setInterval(() => {}, 1000);
  `);
  await f.ready();
  f.processes.stop('SIGINT');
  assert.match((await running).message, /interrupted/);
  assert.equal(f.processes.stopping, true);
  await assert.rejects(f.processes.run(process.execPath, ['-e', '']), /interrupted/);
  assert.equal(escalations, 0);
});

test('preview bounds shutdown of a child and its unresponsive descendants', { timeout: 5000, skip: process.platform === 'win32' }, async t => {
  let escalations = 0;
  const f = await fixture(t, { graceMs: 80, onEscalate: () => escalations++ });
  const running = f.run(`
    process.on('SIGINT', () => {});
    const descendant = require('node:child_process').spawn(process.execPath, ['-e',
      "process.on('SIGINT', () => {}); const server = require('node:net').createServer(); server.listen(0, '127.0.0.1', () => process.stdout.write(JSON.stringify({pid: process.pid, port: server.address().port})));"
    ], { stdio: ['ignore', 'pipe', 'inherit'] });
    descendant.stdout.once('data', data => require('node:fs').writeFileSync(process.env.READY, data));
    setInterval(() => {}, 1000);
  `);
  const descendant = await f.ready();
  f.processes.stop('SIGINT');
  assert.match((await running).message, /SIGKILL/);
  assert.equal(escalations, 1);
  // Socket release proves the descendant stopped even if a container's init
  // process has not reaped its zombie yet.
  for (let i = 0; i < 100; i++) {
    const socket = connect(descendant.port, '127.0.0.1');
    try { await once(socket, 'connect'); }
    catch (error) { assert.equal(error.code, 'ECONNREFUSED'); return; }
    finally { socket.destroy(); }
    await delay(10);
  }
  assert.fail(`Preview left descendant ${descendant.pid} running.`);
});

test('a repeated interrupt immediately stops an unresponsive child', { timeout: 5000 }, async t => {
  const f = await fixture(t, { graceMs: 10000 });
  const running = f.run(`
    process.on('SIGTERM', () => {});
    require('node:fs').writeFileSync(process.env.READY, 'true');
    setInterval(() => {}, 1000);
  `);
  await f.ready();
  f.processes.stop('SIGTERM');
  f.processes.stop('SIGTERM');
  assert.match((await running).message, /SIGKILL/);
});

test('command failures release child ownership and allow the next command', { timeout: 5000 }, async t => {
  const f = await fixture(t);
  await assert.rejects(f.processes.run(join(tmpdir(), 'ourdocs-missing-executable'), []), /ENOENT/);
  assert.match((await f.run('process.exit(7)')).message, /exited with 7/);
  assert.equal(await f.run(''), null);
});
