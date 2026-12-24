import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { existsSync } from 'node:fs';
import { mkdir, open, readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

const root = resolve(import.meta.dirname, '..');
// Repeat editing behaviors that depend on the browser input adapter.
const inputSuites = [
  'editor-browser-test.mjs',
  'editor-interactions-browser-test.mjs',
  'editor-block-start-browser-test.mjs',
  'editor-container-browser-test.mjs',
  'editor-container-exit-drag-browser-test.mjs',
  'editor-table-browser-test.mjs',
  'editor-table-clipboard-browser-test.mjs',
  'editor-nested-tables-browser-test.mjs',
  'editor-nested-table-caret-browser-test.mjs',
  'editor-input-lease-browser-test.mjs',
  'editor-context-browser-test.mjs',
  'editor-slash-browser-test.mjs',
  'editor-insertion-browser-test.mjs',
  'editor-navigation-browser-test.mjs',
  'editor-pointer-selection-browser-test.mjs',
  'editor-touch-selection-browser-test.mjs',
  'editor-lists-browser-test.mjs',
  'editor-nested-lists-browser-test.mjs',
  'editor-clipboard-browser-test.mjs',
  'editor-history-browser-test.mjs',
  'editor-toolbar-clipboard-browser-test.mjs',
  'editor-text-drag-browser-test.mjs',
  'editor-formatting-browser-test.mjs',
  'editor-code-block-browser-test.mjs',
  'editor-code-wrap-browser-test.mjs',
  'editor-mermaid-browser-test.mjs',
  'editor-composition-layout-browser-test.mjs',
  'editor-ime-geometry-browser-test.mjs',
  'editor-ime-activation-browser-test.mjs',
  'editor-trailing-browser-test.mjs',
  'editor-divider-browser-test.mjs',
  'editor-markdown-browser-test.mjs',
  'editor-todo-browser-test.mjs',
];
// These cover shared rendering, controls, and pointer gestures rather than
// the second input adapter. Run them once unless doing a full matrix locally.
const sharedSuites = [
  'editor-table-sizing-browser-test.mjs',
  'editor-table-fill-browser-test.mjs',
  'editor-table-selection-threshold-browser-test.mjs',
  'editor-table-layout-browser-test.mjs',
  'editor-table-spacing-browser-test.mjs',
  'editor-block-spacing-browser-test.mjs',
  'editor-table-overflow-browser-test.mjs',
  'editor-table-axis-scroll-browser-test.mjs',
  'editor-table-guides-browser-test.mjs',
  'editor-table-selection-kind-browser-test.mjs',
  'editor-table-autoscroll-browser-test.mjs',
  'editor-table-scroll-chain-browser-test.mjs',
  'editor-table-selection-paint-browser-test.mjs',
  'editor-menu-trigger-browser-test.mjs',
  'editor-quote-handle-browser-test.mjs',
  'editor-handle-hover-gap-browser-test.mjs',
  'editor-table-handle-hit-browser-test.mjs',
  'editor-whole-table-browser-test.mjs',
  'editor-sorting-browser-test.mjs',
  'editor-heading-folding-browser-test.mjs',
  'editor-drop-indicators-browser-test.mjs',
  'editor-typography-browser-test.mjs',
  'editor-code-copy-browser-test.mjs',
  'editor-placeholder-browser-test.mjs',
];
const allSuites = [...inputSuites, ...sharedSuites];
const compatibilitySuites = process.env.OURDOCS_EDITOR_FULL_COMPATIBILITY === '1'
  ? allSuites : inputSuites;
const workers = Number(process.env.OURDOCS_EDITOR_WORKERS ?? '1');
if (![1, 2].includes(workers)) throw new Error('OURDOCS_EDITOR_WORKERS must be 1 or 2.');
const directory = resolve(root, '.preview/editor-ci');
await mkdir(directory, { recursive: true });
const logPath = resolve(directory, 'preview.log');
const log = await open(logPath, 'w');
const port = process.env.OURDOCS_EDITOR_PORT || '4501';
const env = { ...process.env, OURDOCS_EDITOR_PORT: port, OURDOCS_EDITOR_URL: 'http://127.0.0.1:' + port };
const dependencies = resolve(root, '.preview/editor-ci-deps');
const reaper = process.platform === 'linux'
  ? [resolve(dependencies, 'root/usr/bin/tini'), '/usr/bin/tini', '/bin/tini'].find(path => existsSync(path)) : null;
if (process.platform === 'linux' && !reaper) throw new Error('Linux browser CI requires tini for child reaping.');
if (reaper) console.log('Browser child reaper: ' + reaper);
if (process.platform === 'linux' && existsSync(resolve(dependencies, 'root'))) {
  const architecture = process.arch === 'arm64' ? 'aarch64-linux-gnu' : 'x86_64-linux-gnu';
  env.LD_LIBRARY_PATH = [resolve(dependencies, 'root/usr/lib', architecture), resolve(dependencies, 'root/lib', architecture), env.LD_LIBRARY_PATH].filter(Boolean).join(':');
  env.FONTCONFIG_FILE = resolve(dependencies, 'fonts.conf');
}
const server = spawn(process.execPath, ['scripts/editor-preview.mjs'], {
  cwd: root, env, stdio: ['ignore', log.fd, log.fd],
});
const stopped = once(server, 'exit');
const children = new Set();
let interruptedSignal;
const interrupted = signal => {
  interruptedSignal = signal;
  for (const child of children) child.kill(signal);
  server.kill(signal);
  process.exitCode = 1;
};
const interrupt = () => interrupted('SIGINT');
const terminate = () => interrupted('SIGTERM');
process.once('SIGINT', interrupt);
process.once('SIGTERM', terminate);

async function run(script, overrides = {}) {
  console.log('Running ' + script + ' ' + JSON.stringify(overrides));
  if (process.platform === 'linux') console.log('PID usage before suite: ' + (await readFile('/sys/fs/cgroup/pids.current', 'utf8').catch(() => 'unavailable')).trim());
  if (interruptedSignal) throw new Error('Editor tests interrupted: ' + interruptedSignal);
  const diagnostics = ['editor-trailing-browser-test.mjs', 'editor-markdown-browser-test.mjs'].includes(script)
    ? { DEBUG: [env.DEBUG, 'pw:browser'].filter(Boolean).join(',') } : {};
  // Each browser owns descendants outside Node's direct child list. Adopt and
  // reap them per suite so a long matrix cannot exhaust the runner's PID limit.
  const command = reaper || process.execPath;
  const args = reaper ? ['-s', '-g', '--', process.execPath, 'scripts/' + script] : ['scripts/' + script];
  if (script === 'editor-history-browser-test.mjs') args.push('--strict-growth');
  const child = spawn(command, args, {
    cwd: root, env: { ...env, ...diagnostics, ...overrides }, stdio: 'inherit',
  });
  children.add(child);
  const [code, signal] = await once(child, 'exit').finally(() => children.delete(child));
  if (code !== 0) {
    if (process.platform === 'linux') {
      for (const file of ['/proc/meminfo', '/sys/fs/cgroup/memory.events', '/sys/fs/cgroup/memory.current', '/sys/fs/cgroup/memory.max', '/sys/fs/cgroup/pids.events', '/sys/fs/cgroup/pids.current', '/sys/fs/cgroup/pids.max']) {
        console.error(file + ': ' + await readFile(file, 'utf8').catch(error => error.message));
      }
    }
    throw new Error(script + ' failed: ' + (signal || code));
  }
}

async function runSuites(suites, input) {
  let next = 0;
  let failure;
  // The playground is stateless and each suite runs in its own browser.
  // Finish work already in flight, but do not start another suite after failure.
  await Promise.all(Array.from({ length: workers }, async () => {
    while (next < suites.length && !failure) {
      try {
        await run(suites[next++], input);
      } catch (error) {
        failure ??= error;
      }
    }
  }));
  if (failure) throw failure;
}

try {
  const deadline = Date.now() + 120_000;
  for (;;) {
    if (server.exitCode !== null || server.signalCode !== null) throw new Error('Editor preview exited before readiness; inspect ' + directory);
    try {
      // Readiness must come from our child, not an unrelated server on this port.
      if ((await readFile(logPath, 'utf8')).includes('Editor playground: ' + env.OURDOCS_EDITOR_URL) &&
          (await fetch(env.OURDOCS_EDITOR_URL, { signal: AbortSignal.timeout(1000) })).ok) break;
    } catch {}
    if (Date.now() >= deadline) throw new Error('Editor preview startup timed out; inspect ' + directory);
    await delay(100);
  }
  for (const [fallback, suites] of [['0', allSuites], ['1', compatibilitySuites]]) {
    const input = { OURDOCS_EDITOR_BROWSER: 'chromium', OURDOCS_EDITOR_POLYFILL: fallback };
    const started = performance.now();
    await runSuites(suites, input);
    console.log(`Passed ${suites.length} ${fallback === '1' ? 'compatibility' : 'native'} editor suites in ${((performance.now() - started) / 1000).toFixed(1)}s (${workers} workers).`);
  }
  await run('editor-quote-style-browser-test.mjs', { OURDOCS_EDITOR_BROWSER: 'chromium' });
  await run('editor-tips-browser-test.mjs', { OURDOCS_EDITOR_BROWSER: 'chromium' });
  await run('editor-mobile-keyboard-browser-test.mjs', { OURDOCS_EDITOR_BROWSER: 'chromium' });
  await run('tooltip-browser-test.mjs', { OURDOCS_EDITOR_BROWSER: 'chromium' });
  await run('tooltip-browser-test.mjs', { OURDOCS_EDITOR_BROWSER: 'chromium', OURDOCS_ANCHOR_FALLBACK: '1' });
  await run('tooltip-browser-test.mjs', { OURDOCS_EDITOR_BROWSER: 'chromium', OURDOCS_ANCHOR_FALLBACK: '1', OURDOCS_TOOLTIP_NO_POPOVER: '1' });
  await run('editor-table-hover-browser-test.mjs', { OURDOCS_EDITOR_BROWSER: 'chromium' });
  await run('editor-motion-browser-test.mjs', { OURDOCS_EDITOR_BROWSER: 'chromium' });
  await run('editor-syntax-worker-browser-test.mjs', { OURDOCS_EDITOR_BROWSER: 'chromium' });
  await run('editor-floating-browser-test.mjs', { OURDOCS_EDITOR_BROWSER: 'chromium', OURDOCS_EDITOR_POLYFILL: '0', OURDOCS_ANCHOR_FALLBACK: '0' });
  await run('editor-floating-browser-test.mjs', { OURDOCS_EDITOR_BROWSER: 'chromium', OURDOCS_EDITOR_POLYFILL: '0', OURDOCS_ANCHOR_FALLBACK: '1' });
} finally {
  server.kill('SIGTERM');
  const timeout = setTimeout(() => server.kill('SIGKILL'), 5000);
  try { await stopped; } finally { clearTimeout(timeout); await log.close(); }
  process.removeListener('SIGINT', interrupt);
  process.removeListener('SIGTERM', terminate);
}
