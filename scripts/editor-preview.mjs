import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { mkdir, readFile, copyFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { dirname, join, resolve } from 'node:path';
import { syntaxAssets } from './syntax-assets.mjs';
import { Script } from 'node:vm';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const assets = join(root, '.preview/editor-public');
const port = Number(process.env.OURDOCS_EDITOR_PORT || 4501);
if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('OURDOCS_EDITOR_PORT must be a valid TCP port.');
const build = spawn('moon', ['build', '--release', '--target', 'js', 'frontend/playground', 'editor/highlight_worker'], { cwd: root, stdio: 'inherit' });
await new Promise((resolve, reject) => {
  build.on('error', reject);
  build.on('exit', code => code === 0 ? resolve() : reject(new Error(`MoonBit build exited with ${code}.`)));
});
await mkdir(assets, { recursive: true });
new Script(await readFile(join(root, '_build/js/release/build/ourdocs/frontend/playground/playground.js'), 'utf8'), { filename: 'playground.js' });
await syntaxAssets(assets);
for (const file of ['playground.html', 'playground.css', 'favicon.svg']) await copyFile(join(root, 'frontend/public', file), join(assets, file));
await copyFile(join(root, 'editor/theme.css'), join(assets, 'editor.css'));
await copyFile(join(root, '_build/js/release/build/ourdocs/frontend/playground/playground.js'), join(assets, 'playground.js'));
const types = { 'playground.html': 'text/html; charset=utf-8', 'playground.css': 'text/css', 'editor.css': 'text/css', 'favicon.svg': 'image/svg+xml', 'playground.js': 'text/javascript' };
const server = createServer(async (request, response) => {
  const path = new URL(request.url, `http://127.0.0.1:${port}`).pathname;
  const file = path === '/' ? 'playground.html' : path.slice(1);
  const syntax = /^syntax\/v1\/[a-z-]+\.(js|mjs|wasm|scm|json)$/.test(file) ||
    /^syntax\/languages\/[a-z-]+\.(wasm|scm)$/.test(file);
  if (!Object.hasOwn(types, file) && !syntax) { response.writeHead(404).end('Not found'); return; }
  try {
    const body = await readFile(join(assets, file));
    response.writeHead(200, { 'Content-Type': types[file] || (file.endsWith('.wasm') ? 'application/wasm' : file.endsWith('.scm') ? 'text/plain' : 'text/javascript'), 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' }).end(body);
  } catch { response.writeHead(500).end('Could not read preview asset'); }
});
server.listen(port, '127.0.0.1', () => console.log(`Editor playground: http://127.0.0.1:${port}`));
for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => server.close());
