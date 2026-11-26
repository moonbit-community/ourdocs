import { mkdir, mkdtemp, readFile, writeFile, copyFile, rename, rm } from 'node:fs/promises';
import { resolve, join } from 'node:path';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';
import { verifyCodeLanguageCatalog } from './code-language-catalog.mjs';
import { verifyCodeFileIcons } from './code-file-icons.mjs';

const root = resolve(import.meta.dirname, '..');
const syntaxVersion = 'v1';

export async function syntaxAssets(destination) {
  await Promise.all([verifyCodeLanguageCatalog(), verifyCodeFileIcons()]);
  await mkdir(destination, { recursive: true });
  const staging = await mkdtemp(join(destination, '.syntax-'));
  const out = join(staging, syntaxVersion);
  try {
    await mkdir(out);
    await copyFile(
      join(root, '_build/js/release/build/ourdocs/blocks/highlight_worker/highlight_worker.js'),
      join(out, 'worker.js'),
    );
    await build({
      stdin: {
        contents: "export { LiveTokenizer, tokenNames } from '@pierre/highlights';",
        resolveDir: root,
      },
      bundle: true,
      minify: true,
      format: 'esm',
      platform: 'browser',
      outfile: join(out, 'pierre.mjs'),
    });
    for (const name of ['LICENSE', 'NOTICE']) {
      await copyFile(
        join(root, 'node_modules', '@pierre/highlights', name + '.md'),
        join(out, 'pierre-' + name),
      );
    }
    await copyFile(join(root, 'editor/browser/code_file_icons.LICENSE'), join(out, 'material-icon-theme-LICENSE'));
    await copyFile(join(root, 'editor/browser/assets/moonbit-vscode-file.LICENSE'), join(out, 'moonbit-vscode-file-LICENSE'));
    const manifest = {};
    for (const file of ['worker.js', 'pierre.mjs']) {
      const digest = createHash('sha256').update(await readFile(join(out, file))).digest('hex');
      manifest['/syntax/' + syntaxVersion + '/' + file] = digest;
    }
    await writeFile(join(out, 'manifest.json'), JSON.stringify(manifest));

    // Replace the generated directory so a reused preview drops obsolete assets.
    const syntax = join(destination, 'syntax');
    await rm(syntax, { recursive: true, force: true });
    await rename(staging, syntax);
  } finally {
    await rm(staging, { recursive: true, force: true });
  }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  await syntaxAssets(resolve(process.argv[2] || '.preview/editor-public'));
}
