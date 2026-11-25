import { mkdir, readFile, writeFile, copyFile } from 'node:fs/promises';
import { resolve, join } from 'node:path';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
const root = resolve(import.meta.dirname, '..');
const npm = join(root, 'node_modules');
const standaloneGrammars = ['javascript', 'typescript', 'python', 'json', 'bash', 'php'];
const lumisGrammars = [
  'rust', 'go', 'java', 'c', 'cpp', 'csharp', 'ruby', 'ocaml', 'wat', 'make', 'asm', 'commonlisp', 'scheme',
];
export const syntaxVersion = 'v1';
export const moonbitSourceRevision = '389cc6c59c1da40e1be1d0e7c78a2546f642bce0';
export async function syntaxAssets(destination) {
  const out = join(destination, 'syntax', syntaxVersion);
  const optional = join(destination, 'syntax', 'languages');
  await mkdir(out, { recursive: true });
  await mkdir(optional, { recursive: true });
  const lazySyntax = {}, integrity = {};
  async function writeOptionalGrammar(language, wasm, query) {
    integrity[language] = {};
    for (const [extension, bytes] of [['wasm', wasm], ['scm', query]]) {
      const file = language + '.' + extension;
      const digest = createHash('sha256').update(bytes).digest();
      lazySyntax['/syntax/languages/' + file] = digest.toString('hex');
      integrity[language][extension] = 'sha256-' + digest.toString('base64');
      await writeFile(join(optional, file), bytes);
    }
  }
  const wasmHash = 'da01afaedb937841e1d93f9e5c8df3d0cb659d329d2f37444d27087dfb0b9e67';
  const moonbit = await readFile(join(root, 'editor/syntax/moonbit.wasm'));
  if (createHash('sha256').update(moonbit).digest('hex') !== wasmHash) throw new Error('Vendored MoonBit grammar checksum mismatch');
  await writeFile(join(out, 'moonbit.wasm'), moonbit);
  for (const language of standaloneGrammars) {
    const pkg = join(npm, 'tree-sitter-' + language);
    // The PHP-only grammar accepts snippets with or without an opening tag.
    const parser = language === 'php' ? 'php_only' : language;
    const wasm = await readFile(join(pkg, 'tree-sitter-' + parser + '.wasm'));
    let query = await readFile(join(pkg, 'queries/highlights.scm'), 'utf8');
    if (language === 'typescript') query = await readFile(join(npm, 'tree-sitter-javascript/queries/highlights.scm'), 'utf8') + '\n' + query;
    if (language === 'php') {
      await writeOptionalGrammar(language, wasm, query);
    } else {
      await writeFile(join(out, language + '.wasm'), wasm);
      await writeFile(join(out, language + '.scm'), query);
    }
    await copyFile(join(pkg, 'LICENSE'), join(out, language + '-LICENSE'));
  }
  for (const language of lumisGrammars) {
    const pkg = join(npm, '@lumis-sh', 'wasm-' + language);
    const { languages, parser } = JSON.parse(await readFile(join(pkg, 'lumis.json'), 'utf8'));
    const query = languages[language]?.highlights;
    const wasm = await readFile(join(pkg, 'tree-sitter-' + language + '.wasm'));
    if (!query || createHash('sha256').update(wasm).digest('hex') !== parser.sha256) {
      throw new Error('Invalid parser or highlight query for ' + language);
    }
    await writeOptionalGrammar(language, wasm, query);
  }
  await copyFile(join(npm, '@lumis-sh/wasm-rust/LICENSE'), join(out, 'lumis-LICENSE'));
  await copyFile(join(root, 'editor/syntax/GRAMMAR-NOTICES'), join(out, 'grammar-LICENSE'));
  await copyFile(join(root, 'editor/syntax/moonbit.scm'), join(out, 'moonbit.scm'));
  await copyFile(join(root, 'editor/syntax/MOONBIT-LICENSE'), join(out, 'moonbit-LICENSE'));
  await copyFile(join(root, 'node_modules/web-tree-sitter/web-tree-sitter.js'), join(out, 'runtime.mjs'));
  await copyFile(join(root, 'node_modules/web-tree-sitter/web-tree-sitter.wasm'), join(out, 'web-tree-sitter.wasm'));
  await copyFile(join(root, 'node_modules/web-tree-sitter/LICENSE'), join(out, 'runtime-LICENSE'));
  await copyFile(join(root, '_build/js/release/build/ourdocs/blocks/highlight_worker/highlight_worker.js'), join(out, 'worker.js'));
  // Older service workers only intercept the flat v1 directory. The new worker
  // can load the optional directory before its own service worker activates.
  await writeFile(join(out, 'languages.mjs'), 'export default ' + JSON.stringify(integrity) + ';\n');
  await writeFile(join(optional, 'manifest.json'), JSON.stringify(lazySyntax));
  const files = ['worker.js', 'runtime.mjs', 'web-tree-sitter.wasm', 'languages.mjs',
    ...['moonbit', ...standaloneGrammars.filter(lang => lang !== 'php')].flatMap(lang => [lang + '.wasm', lang + '.scm'])];
  const manifest = {};
  for (const file of files) manifest['/syntax/'+syntaxVersion+'/'+file] = createHash('sha256').update(await readFile(join(out,file))).digest('hex');
  await writeFile(join(out, 'manifest.json'), JSON.stringify(manifest));
}
if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) await syntaxAssets(resolve(process.argv[2] || '.preview/editor-public'));
