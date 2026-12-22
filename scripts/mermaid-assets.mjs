import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';

const require = createRequire(import.meta.url);
const packageRoot = dirname(require.resolve('mermaid/package.json'));
const path = '/mermaid/';

export async function mermaidAssets() {
  const [runtime, frame] = await Promise.all([
    readFile(join(packageRoot, 'dist/mermaid.min.js'), 'utf8'),
    readFile(new URL('../editor/browser/mermaid-frame.js', import.meta.url), 'utf8'),
  ]);
  const source = runtime + '\n' + frame;
  // The editor loads this asset as the one script in a sandboxed srcdoc frame.
  if (/<\/script[\s/>]/i.test(source)) throw new Error('Mermaid bundle contains an HTML script delimiter');
  return [[path + 'render.js', Buffer.from(source)]];
}

export async function writeMermaidNotices(destination) {
  const directory = join(destination, path);
  await mkdir(directory, { recursive: true });
  for (const file of ['LICENSE', 'THIRD_PARTY_NOTICES']) {
    await writeFile(join(directory, file), await readFile(join(packageRoot, file)));
  }
}
