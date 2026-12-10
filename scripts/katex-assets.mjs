import { mkdir, readFile, readdir, writeFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';

const require = createRequire(import.meta.url);
const katexRoot = dirname(require.resolve('katex/package.json'));
export const katexFont = /^fonts\/KaTeX_[A-Za-z0-9-]+\.woff2$/;

export async function katexAssets() {
  const dist = join(katexRoot, 'dist');
  const fonts = (await readdir(join(dist, 'fonts')))
    .map(name => 'fonts/' + name)
    .filter(path => katexFont.test(path))
    .sort();
  const files = ['katex.min.js', 'katex.min.css', ...fonts];
  return Promise.all(files.map(async path => ['/katex/' + path, await readFile(join(dist, path))]));
}

export async function writeKatexLicense(destination) {
  const dir = join(destination, 'katex');
  await mkdir(dir, { recursive: true });
  await writeFile(join(dir, 'LICENSE'), await readFile(join(katexRoot, 'LICENSE')));
}
