import { mkdir, readFile, writeFile, copyFile } from 'node:fs/promises';
import { resolve, join } from 'node:path';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
const root = resolve(import.meta.dirname, '..');
export const syntaxVersion = 'v1';
export const moonbitSourceRevision = '389cc6c59c1da40e1be1d0e7c78a2546f642bce0';
export async function syntaxAssets(destination) {
  const out = join(destination, 'syntax', syntaxVersion);
  const cache = join(root, '.preview', 'syntax-cache');
  await mkdir(out, { recursive: true }); await mkdir(cache, { recursive: true });
  const wasmHash = 'da01afaedb937841e1d93f9e5c8df3d0cb659d329d2f37444d27087dfb0b9e67';
  const cached = join(cache, wasmHash + '.wasm');
  let moonbit;
  try { moonbit = await readFile(cached); } catch {
    const response = await fetch('https://moonbitlang.github.io/tree-sitter-moonbit/tree-sitter-moonbit.wasm', { signal: AbortSignal.timeout(30000) });
    if (!response.ok) throw new Error('Could not obtain pinned MoonBit grammar');
    moonbit = Buffer.from(await response.arrayBuffer());
  }
  if (createHash('sha256').update(moonbit).digest('hex') !== wasmHash) throw new Error('MoonBit grammar checksum changed; review and repin the asset before building');
  await writeFile(cached, moonbit); await writeFile(join(out, 'moonbit.wasm'), moonbit);
  for (const language of ['javascript','typescript','python','json','bash']) {
    const pkg = join(root, 'node_modules', 'tree-sitter-' + language);
    await copyFile(join(pkg, 'tree-sitter-' + language + '.wasm'), join(out, language + '.wasm'));
    let query = await readFile(join(pkg, 'queries/highlights.scm'), 'utf8');
    if (language === 'typescript') query = await readFile(join(root, 'node_modules/tree-sitter-javascript/queries/highlights.scm'), 'utf8') + '\n' + query;
    await writeFile(join(out, language + '.scm'), query);
    await copyFile(join(pkg, 'LICENSE'), join(out, language + '-LICENSE'));
  }
  await copyFile(join(root, 'editor/syntax/moonbit.scm'), join(out, 'moonbit.scm'));
  await copyFile(join(root, 'editor/syntax/MOONBIT-LICENSE'), join(out, 'moonbit-LICENSE'));
  await copyFile(join(root, 'node_modules/web-tree-sitter/web-tree-sitter.js'), join(out, 'runtime.mjs'));
  await copyFile(join(root, 'node_modules/web-tree-sitter/web-tree-sitter.wasm'), join(out, 'web-tree-sitter.wasm'));
  await copyFile(join(root, 'node_modules/web-tree-sitter/LICENSE'), join(out, 'runtime-LICENSE'));
  await copyFile(join(root, '_build/js/release/build/ourdocs/blocks/highlight_worker/highlight_worker.js'), join(out, 'worker.js'));
  const files = ['worker.js', 'runtime.mjs', 'web-tree-sitter.wasm', ...['moonbit','javascript','typescript','python','json','bash'].flatMap(lang => [lang+'.wasm', lang+'.scm'])];
  const manifest = {};
  for (const file of files) manifest['/syntax/'+syntaxVersion+'/'+file] = createHash('sha256').update(await readFile(join(out,file))).digest('hex');
  await writeFile(join(out, 'manifest.json'), JSON.stringify(manifest));
}
if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) await syntaxAssets(resolve(process.argv[2] || '.preview/editor-public'));
