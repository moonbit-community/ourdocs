import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, readFile, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createHash } from 'node:crypto';
import { shellAssets } from './shell-assets.mjs';

test('shell publishing binds immutable HTML/assets and is deterministic', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'ourdocs-shell-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  await mkdir(join(dir, 'syntax/v1'), { recursive: true });
  const grammar = Buffer.from('grammar'), sha = createHash('sha256').update(grammar).digest('hex');
  for (const [path, value] of [
    ['index.html', '<html><head><link href="/styles.css"><script src="/app.js"></script></head><body></body></html>'],
    ['app.js', 'app'], ['styles.css', 'style'], ['editor.css', 'editor'], ['favicon.svg', 'icon'],
    ['syntax/v1/manifest.json', JSON.stringify({'/syntax/v1/moonbit.wasm':sha})], ['syntax/v1/moonbit.wasm', grammar],
  ]) await writeFile(join(dir, path), value);
  const manifest = await shellAssets(dir), html = await readFile(join(dir, 'index.html'), 'utf8');
  assert.match(html, new RegExp('/shell/' + manifest.build + '/app.js'));
  assert.match(html, new RegExp('ourdocs-build" content="' + manifest.build));
  for (const [path, digest] of Object.entries(manifest.files)) {
    const bytes = await readFile(join(dir, 'shell', manifest.build, path));
    assert.equal(createHash('sha256').update(bytes).digest('hex'), digest);
  }
  assert.deepEqual(await shellAssets(dir), manifest);
  await writeFile(join(dir, 'app.js'), 'new app');
  const next = await shellAssets(dir);
  assert.notEqual(next.build, manifest.build);
  assert.equal(await readFile(join(dir, 'shell', manifest.build, 'app.js'), 'utf8'), 'app');
});
