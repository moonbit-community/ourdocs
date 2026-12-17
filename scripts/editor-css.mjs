import { readFile, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';

const componentOrder = [
  'base.css',
  'modal/modal.css',
  'overlay/overlay.css',
  'menu/menu.css',
  'select/select.css',
  'text_field/text_field.css',
  'copy/copy.css',
  'tips/tips.css',
  'kbd/kbd.css',
  'toast/toast.css',
  'tooltip/tooltip.css',
];

export async function writeEditorCss(root, assets) {
  const files = [
    ...componentOrder.map(path => join(root, 'frontend/base_ui', path)),
    join(root, 'editor/theme.css'),
  ];
  const css = (await Promise.all(files.map(path => readFile(path, 'utf8')))).join('\n');
  await writeFile(join(assets, 'editor.css'), css);
}

if (process.argv[1] && resolve(process.argv[1]) === resolve(new URL(import.meta.url).pathname)) {
  const [destination] = process.argv.slice(2);
  if (!destination) throw new Error('Usage: node scripts/editor-css.mjs <public-directory>');
  await writeEditorCss(resolve('.'), resolve(destination));
}
