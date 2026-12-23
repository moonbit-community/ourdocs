import { readFile, readdir } from 'node:fs/promises';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const workspace = fileURLToPath(new URL('../', import.meta.url));
const upstream = join(workspace, '.mooncakes/moonbit-community/office-viewer/public');

export async function officeAssets() {
  const viewer = await readFile(join(workspace, '_build/js/release/build/ourdocs/frontend/office_viewer/office_viewer.js'));
  const local = join(workspace, 'frontend/public');
  const [html, upstreamCss, hostCss, fonts, licenses, notices] = await Promise.all([
    readFile(join(local, 'office-viewer.html')),
    readFile(join(upstream, 'styles.css'), 'utf8'),
    readFile(join(local, 'office-viewer.css'), 'utf8'),
    readdir(join(upstream, 'fonts')),
    readdir(join(upstream, 'fonts/LICENSES')),
    readdir(join(upstream, 'licenses')),
  ]);
  const paths = [
    'page-thumbnails.css', 'page-thumbnails.js',
    ...fonts.filter(name => name.endsWith('.ttf')).sort().map(name => 'fonts/' + name),
    ...licenses.sort().map(name => 'fonts/LICENSES/' + name),
    ...notices.sort().map(name => 'licenses/' + name),
  ];
  return [
    ['/office/index.html', html],
    ['/office/viewer.js', viewer],
    ['/office/styles.css', Buffer.from(upstreamCss + '\n' + hostCss)],
    ...await Promise.all(paths.map(async path => ['/office/' + path, await readFile(join(upstream, path))])),
  ];
}
