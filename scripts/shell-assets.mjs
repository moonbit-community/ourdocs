import { createHash } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { resolve, join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { Script } from 'node:vm';

const hash = bytes => createHash('sha256').update(bytes).digest('hex');
// Development/build tooling only: publish an immutable, verified public shell.
export async function shellAssets(destination) {
  const syntax = JSON.parse(await readFile(join(destination, 'syntax/v1/manifest.json'), 'utf8'));
  const paths = ['/index.html', '/app.js', '/styles.css', '/editor.css', '/favicon.svg', '/syntax/v1/manifest.json', ...Object.keys(syntax)];
  if (paths.length > 40 || Object.keys(syntax).some(path => !/^\/syntax\/v1\/[a-z-]+\.(js|mjs|wasm|scm)$/.test(path))) throw new Error('Invalid syntax manifest');
  const resources = new Map(await Promise.all(paths.map(async path => [path, await readFile(join(destination, path))])));
  new Script(resources.get('/app.js').toString(), { filename: 'app.js' });
  const template = resources.get('/index.html').toString()
    .replace(/<meta name="ourdocs-build" content="[a-f0-9]{64}" \/>\n/g, '')
    .replace(/\/shell\/[a-f0-9]{64}\//g, '/');
  resources.set('/index.html', Buffer.from(template));
  // Hash original inputs, then bind the HTML to this directory. No self-hash.
  const build = hash(JSON.stringify(paths.map(path => [path, hash(resources.get(path))])));
  const prefix = '/shell/' + build;
  const html = template.replace('</head>', '<meta name="ourdocs-build" content="' + build + '" />\n</head>')
    .replace(/(href|src)="\/(app\.js|styles\.css|editor\.css|favicon\.svg)"/g, (_, attr, file) => attr + '="' + prefix + '/' + file + '"');
  resources.set('/index.html', Buffer.from(html));
  const files = {};
  for (const [path, bytes] of resources) {
    const out = join(destination, prefix, path);
    await mkdir(resolve(out, '..'), { recursive: true });
    await writeFile(out, bytes);
    files[path] = hash(bytes);
  }
  const manifest = { version: 3, build, files };
  await writeFile(join(destination, prefix, 'shell.json'), JSON.stringify(manifest));
  await writeFile(join(destination, 'index.html'), html);
  await writeFile(join(destination, 'shell.json'), JSON.stringify(manifest));
  return manifest;
}
if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) await shellAssets(resolve(process.argv[2]));
