import { readFile, readdir } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';

const require = createRequire(import.meta.url);
const root = dirname(require.resolve('pdfjs-dist/package.json'));
const files = new Map([
  ['LICENSE', 'LICENSE'],
  ['pdf.mjs', 'legacy/build/pdf.min.mjs'],
  ['pdf.worker.mjs', 'legacy/build/pdf.worker.min.mjs'],
  ['pdf_viewer.mjs', 'legacy/web/pdf_viewer.mjs'],
  ['pdf_viewer.css', 'legacy/web/pdf_viewer.css'],
]);
const directories = new Map([
  ['cmaps', 'cmaps'],
  ['standard_fonts', 'standard_fonts'],
  ['wasm', 'wasm'],
  ['iccs', 'iccs'],
  ['images', 'legacy/web/images'],
]);

export async function pdfAssets() {
  const entries = await Promise.all([...directories].map(async ([output, source]) => {
    const names = await readdir(join(root, source));
    return names.sort().filter(name => !name.startsWith('quickjs-'))
      .map(name => [join(output, name), join(source, name)]);
  }));
  return Promise.all([...files, ...entries.flat()].map(async ([path, source]) => {
    const bytes = await readFile(join(root, source));
    // PDF.js uses generic selectors such as .sidebar and :root.
    const content = path === 'pdf_viewer.css'
      ? Buffer.from('@scope (.attachment-pdf-stage) {\n' + bytes.toString().replace(/^:root \{/gm, ':scope {') + '\n}\n')
      : bytes;
    return ['/pdf/' + path, content];
  }));
}
