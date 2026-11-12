#!/usr/bin/env node
import { spawn, spawnSync } from 'node:child_process';
import { mkdir, readFile, writeFile, rm, copyFile } from 'node:fs/promises';
import { dirname, resolve, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { syntaxAssets } from './syntax-assets.mjs';
import { shellAssets } from './shell-assets.mjs';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const preview = join(root, '.preview');
const args = new Set(process.argv.slice(2));
for (const arg of args) {
  if (!['--reset', '--prepare'].includes(arg)) throw new Error(`Unknown argument: ${arg}`);
}
const port = Number(process.env.OURDOCS_PORT || 4500);
if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('OURDOCS_PORT must be between 1 and 65535.');
const db = resolve(process.env.OURDOCS_DB || join(preview, 'ourdocs.sqlite'));
const assets = join(preview, 'public');
const lock = join(preview, 'runner.json');
const env = { ...process.env, OURDOCS_DB: db, OURDOCS_ASSETS: assets, OURDOCS_PORT: String(port) };
for (const [name, tool] of [['OURDOCS_FFMPEG', 'ffmpeg'], ['OURDOCS_FFPROBE', 'ffprobe']]) {
  if (!env[name]) {
    const found = spawnSync('which', [tool], { encoding: 'utf8' });
    if (found.status === 0) env[name] = found.stdout.trim();
  }
}
let child;
let stopping = false;
let ownsLock = false;

async function cleanup() {
  if (ownsLock) await rm(lock, { force: true });
}
function stop(signal) {
  stopping = true;
  if (child) child.kill(signal);
}
process.on('SIGINT', () => stop('SIGINT'));
process.on('SIGTERM', () => stop('SIGTERM'));

async function run(command, commandArgs, cwd = root) {
  if (stopping) throw new Error('Preview startup interrupted.');
  child = spawn(command, commandArgs, { cwd, env, stdio: 'inherit' });
  await new Promise((resolve, reject) => {
    child.once('error', reject);
    child.once('exit', (code, signal) => code === 0 ? resolve() : reject(new Error(`${command} exited with ${signal || code}.`)));
  });
  child = undefined;
}

try {
  await mkdir(preview, { recursive: true });
  try {
    const previous = JSON.parse(await readFile(lock, 'utf8'));
    try { process.kill(previous.pid, 0); throw new Error(`A preview runner is already active (PID ${previous.pid}). Stop it before restarting or resetting.`); }
    catch (error) { if (error.code !== 'ESRCH') throw error; }
    await rm(lock, { force: true });
  } catch (error) { if (error.code !== 'ENOENT') throw error; }
  await writeFile(lock, JSON.stringify({ pid: process.pid }), { flag: 'wx' });
  ownsLock = true;
  await mkdir(dirname(db), { recursive: true });
  if (args.has('--reset')) {
    for (const suffix of ['', '-wal', '-shm']) await rm(db + suffix, { force: true });
    console.log('Reset local preview data.');
  }
  console.log('Building MoonBit frontend and native backend…');
  await run('moon', ['build', '--release']);
  await mkdir(assets, { recursive: true });
  await copyFile(join(root, 'editor/theme.css'), join(assets, 'editor.css'));
  await syntaxAssets(assets);
  for (const file of ['index.html', 'styles.css', 'favicon.svg', 'offline-worker.js']) await copyFile(join(root, 'frontend/public', file), join(assets, file));
  await copyFile(join(root, '_build/js/release/build/ourdocs/frontend/main/main.js'), join(assets, 'app.js'));
  await shellAssets(assets);
  await run(join(root, '_build/native/release/build/ourdocs/backend/seed/seed.exe'), []);
  if (!args.has('--prepare')) {
    console.log(`Preview URL: http://127.0.0.1:${port}`);
    console.log('Test usernames: alice, bob, charlie | Password: Ourdocs123!');
    console.log(`SQLite: ${db}`);
    console.log('Press Ctrl+C to stop. Restarting preserves data; use --reset to reset fixtures.');
    await run(join(root, '_build/native/release/build/ourdocs/backend/server/server.exe'), []);
  }
} catch (error) {
  if (!stopping) { console.error(error.message); process.exitCode = 1; }
} finally {
  await cleanup();
}
