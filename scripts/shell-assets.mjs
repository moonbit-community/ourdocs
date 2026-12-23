import { createHash } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { resolve, join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { Script } from 'node:vm';
import { gzipSync } from 'node:zlib';
import { katexAssets, writeKatexLicense } from './katex-assets.mjs';
import { mermaidAssets, writeMermaidNotices } from './mermaid-assets.mjs';
import { pdfAssets } from './pdf-assets.mjs';
import { officeAssets } from './office-assets.mjs';

const hash = bytes => createHash('sha256').update(bytes).digest('hex');
const syntaxPath = /^\/syntax\/v1\/[a-z-]+\.(js|mjs|wasm|scm)$/;
const lazySyntaxPath = /^\/syntax\/languages\/[a-z-]+\.(wasm|scm)$/;

// Development/build tooling only: publish an immutable, verified public shell.
export async function shellAssets(destination, { includeOffice = true } = {}) {
  const syntax = Object.entries(JSON.parse(await readFile(join(destination, 'syntax/v1/manifest.json'), 'utf8')));
  // Existing service workers accept at most 32 required syntax files.
  if (!syntax.length || syntax.length > 32 || syntax.some(([path]) => !syntaxPath.test(path))) {
    throw new Error('Invalid syntax manifest');
  }
  const optional = Object.entries(JSON.parse(await readFile(join(destination, 'syntax/languages/manifest.json'), 'utf8').catch(error => {
    if (error.code === 'ENOENT') return '{}';
    throw error;
  })));
  if (optional.length > 64 || optional.some(([path]) => !lazySyntaxPath.test(path))) {
    throw new Error('Invalid optional syntax manifest');
  }
  const appFiles = [
    '/index.html', '/app.js', '/styles.css', '/editor.css', '/favicon.svg',
    '/syntax/v1/manifest.json', ...syntax.map(([path]) => path),
  ];
  const math = await katexAssets();
  const mermaid = await mermaidAssets();
  const pdf = await pdfAssets();
  const office = includeOffice ? await officeAssets() : [];
  const required = [...appFiles, ...math.map(([path]) => path)];
  if (required.length > 64) throw new Error('Application shell exceeds the verified asset limit');
  const paths = [...required, ...optional.map(([path]) => path), ...mermaid.map(([path]) => path), ...pdf.map(([path]) => path), ...office.map(([path]) => path)];
  const resources = new Map([
    ...await Promise.all([...appFiles, ...optional.map(([path]) => path)].map(async path =>
      [path, await readFile(join(destination, path))])),
    ...math,
    ...mermaid,
    ...pdf,
    ...office,
  ]);
  for (const [path, digest] of [...syntax, ...optional]) {
    if (hash(resources.get(path)) !== digest) throw new Error('Syntax digest mismatch for ' + path);
  }
  new Script(resources.get('/app.js').toString(), { filename: 'app.js' });
  const template = resources.get('/index.html').toString()
    .replace(/<meta name="ourdocs-build" content="[a-f0-9]{64}" \/>\n/g, '')
    .replace(/\/shell\/[a-f0-9]{64}\//g, '/');
  resources.set('/index.html', Buffer.from(template));
  // Hash original inputs, then bind the HTML to this directory. No self-hash.
  const build = hash(JSON.stringify(paths.map(path => [path, hash(resources.get(path))])));
  const prefix = '/shell/' + build;
  const html = template.replace('</head>', '<meta name="ourdocs-build" content="' + build + '" />\n</head>')
    .replace(/(href|src)="\/(app\.js|styles\.css|editor\.css|favicon\.svg|katex\/katex\.min\.(?:js|css))"/g, (_, attr, file) => attr + '="' + prefix + '/' + file + '"');
  resources.set('/index.html', Buffer.from(html));
  for (const [path, bytes] of resources) {
    const out = join(destination, prefix, path);
    await mkdir(resolve(out, '..'), { recursive: true });
    await writeFile(out, bytes);
    if (bytes.length >= 65536 && /\.(?:js|mjs|css|wasm)$/.test(path)) {
      await writeFile(out + '.gz', gzipSync(bytes));
    }
  }
  const files = Object.fromEntries(required.map(path => [path, hash(resources.get(path))]));
  await writeKatexLicense(join(destination, prefix));
  await writeMermaidNotices(join(destination, prefix));
  const manifest = { version: 3, build, files, lazyMermaid: Object.fromEntries(mermaid.map(([path, bytes]) => [path, hash(bytes)])) };
  if (optional.length) manifest.lazySyntax = Object.fromEntries(optional);
  await writeFile(join(destination, prefix, 'shell.json'), JSON.stringify(manifest));
  await writeFile(join(destination, 'index.html'), html);
  await writeFile(join(destination, 'shell.json'), JSON.stringify(manifest));
  return manifest;
}
if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) await shellAssets(resolve(process.argv[2]));
