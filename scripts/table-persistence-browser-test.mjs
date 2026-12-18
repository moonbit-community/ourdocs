import { writeEditorCss } from './editor-css.mjs';
import { syntaxAssets } from './syntax-assets.mjs';
import { shellAssets } from './shell-assets.mjs';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
import { existsSync } from 'node:fs';
import { mkdir, mkdtemp, copyFile, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { chromium, request } from 'playwright';

const root = resolve(import.meta.dirname, '..');
const directory = await mkdtemp(join(root, '.preview/table-persistence-'));
const assets = join(directory, 'public');
await mkdir(assets);
await syntaxAssets(assets);
for (const file of ['index.html', 'styles.css', 'favicon.svg', 'offline-worker.js']) await copyFile(join(root, 'frontend/public', file), join(assets, file));
await writeEditorCss(root, assets);
await copyFile(join(root, '_build/js/release/build/ourdocs/frontend/main/main.js'), join(assets, 'app.js'));
await shellAssets(assets);
const port = Number(process.env.OURDOCS_LIFECYCLE_PORT || 4518);
const baseURL = 'http://127.0.0.1:' + port;
const env = { ...process.env, OURDOCS_DB: join(directory, 'data.sqlite'), OURDOCS_ASSETS: assets, OURDOCS_PORT: String(port) };
const dependencies = join(root, '.preview/editor-ci-deps');
if (process.platform === 'linux' && existsSync(join(dependencies, 'root'))) {
  const architecture = process.arch === 'arm64' ? 'aarch64-linux-gnu' : 'x86_64-linux-gnu';
  env.LD_LIBRARY_PATH = [join(dependencies, 'root/usr/lib', architecture), join(dependencies, 'root/lib', architecture), env.LD_LIBRARY_PATH].filter(Boolean).join(':');
  env.FONTCONFIG_FILE = join(dependencies, 'fonts.conf');
}
const seed = spawnSync(join(root, '_build/native/release/build/ourdocs/backend/seed/seed.exe'), [], { env, encoding: 'utf8' });
assert.equal(seed.status, 0, seed.stderr);
let server, serverLog = '';
async function start() {
  server = spawn(join(root, '_build/native/release/build/ourdocs/backend/server/server.exe'), [], { env, stdio: ['ignore', 'pipe', 'pipe'] });
  server.stdout.on('data', value => { serverLog += value; });
  server.stderr.on('data', value => { serverLog += value; });
  for (let attempt = 0; attempt < 100; attempt++) {
    if (server.exitCode !== null) throw new Error('Server exited: ' + serverLog);
    try { if ((await fetch(baseURL + '/api/health')).ok) return; } catch {}
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  throw new Error('Server startup timed out: ' + serverLog);
}
async function stop() {
  if (server && server.exitCode === null) { const ended = once(server, 'exit'); server.kill('SIGTERM'); await ended; }
}
const browser = await chromium.launch({ headless: true, env, ...(process.env.PLAYWRIGHT_CHANNEL ? { channel: process.env.PLAYWRIGHT_CHANNEL } : {}) });
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, reducedMotion: 'reduce' });
if (process.env.OURDOCS_FORCE_FALLBACK === '1') await context.addInitScript(() => Object.defineProperty(window, 'EditContext', { value: undefined, configurable: true }));
const page = await context.newPage(), errors = [];
page.on('pageerror', error => errors.push(error.message));
let assertions = 0;
const check = (value, message) => { assert.ok(value, message); assertions++; };
const api = await request.newContext({ baseURL, extraHTTPHeaders: { 'X-Ourdocs-Request': '1' } });
const unprotected = await request.newContext({ baseURL });
try {
  await start();
  await api.post('/api/login', {data:{username:'alice',password:'Ourdocs123!'}});
  const response=await api.post('/api/spaces/product/documents',{data:{request_id:'abcdef0123456789abcdef0123456789',title:'Table persistence'}});
  assert.ok(response.ok(),await response.text());const document=await response.json();
  await page.goto(baseURL+'/login');await page.getByLabel('Username or email',{exact:true}).fill('alice');await page.getByLabel('Password',{exact:true}).fill('Ourdocs123!');await page.getByRole('button',{name:'Sign in',exact:true}).click();await page.getByRole('button',{name:'New document',exact:true}).waitFor();
  await page.goto(baseURL+'/documents/'+document.id);const surface=page.locator('.blocks-surface'),table=surface.locator('[data-table-content]');await surface.click();await page.keyboard.insertText('/table');await page.locator('[data-command-id=table]').click();await table.waitFor();
  await page.keyboard.insertText('Persisted header');await page.keyboard.press('Tab');await page.keyboard.insertText('中文 😀');
  await page.waitForFunction(()=>document.querySelector('[data-save-status="saved"]'));
  await page.waitForFunction(async id=>{const result=await fetch('/api/documents/'+id).then(r=>r.json());return result.content.schema_version===8},document.id);
  const snapshot=await (await api.get('/api/documents/'+document.id)).json();check(snapshot.content.schema_version===8,'table document is durably saved with schema 8');
  const assertRestored=async()=>{await table.waitFor();check(await table.locator('tr').count()===3&&await table.locator('[data-table-cell]').count()===9,'saved grid restores after reload');check((await table.textContent()).includes('Persisted header')&&(await table.textContent()).includes('中文 😀'),'saved cell text and Unicode restore');check(await table.getAttribute('data-table-alignment')==='center','new table centered alignment survives reload');};
  await page.reload();await assertRestored();
  await stop();await start();await page.reload();await assertRestored();
  await page.keyboard.press('Escape');await table.locator('[data-table-cell]').last().locator('p').click();await page.keyboard.insertText('After reload');await page.waitForFunction(()=>document.querySelector('[data-save-status="saved"]'));await page.reload();await table.getByText('After reload',{exact:true}).waitFor();check(true,'restored table remains editable and persists another reload');
  const cells=table.locator('[data-table-cell]'),toolbar=page.locator('[data-grid-toolbar]');
  await cells.first().hover();await cells.first().locator('[data-table-cell-select]').click();await cells.nth(4).locator('p').click({modifiers:['Shift']});await toolbar.locator('[data-grid-action=merge]').click();
  await page.waitForFunction(()=>document.querySelectorAll('[data-table-content] [data-table-cell]').length===6&&document.querySelector('[data-save-status="saved"]'));
  await page.reload();await table.waitFor();check(await cells.count()===6&&await cells.first().getAttribute('rowspan')==='2'&&await cells.first().getAttribute('colspan')==='2','merged spans restore from durable state after reload');
  check((await cells.first().textContent()).includes('Persisted header')&&(await cells.first().textContent()).includes('中文 😀'),'merged contents survive save and reload');
  await stop();await start();await page.reload();await table.waitFor();check(await cells.count()===6,'merged cells survive a backend restart');
  await cells.first().hover();await cells.first().locator('[data-table-cell-select]').click();await toolbar.locator('[data-grid-action=split]').click();
  await page.waitForFunction(()=>document.querySelectorAll('[data-table-content] [data-table-cell]').length===9&&document.querySelector('[data-save-status="saved"]'));await page.reload();await table.waitFor();check(await cells.count()===9,'split state is durable and reloadable');
  await page.keyboard.press('Escape');
  const row = table.locator('tr').last();
  const rowBox = await row.boundingBox();
  const resizeBy = 70;
  const rowEdge = { x: rowBox.x + rowBox.width / 2, y: rowBox.y + rowBox.height - 1 };
  await page.mouse.move(rowEdge.x, rowEdge.y);
  await page.mouse.down();
  await page.mouse.move(rowEdge.x, rowEdge.y + resizeBy, { steps: 5 });
  await page.mouse.up();
  await page.waitForFunction(expectedHeight => {
    const row = document.querySelector('[data-table-content] tr:last-child');
    return row && Math.abs(parseFloat(row.style.height) - expectedHeight) <= 1 &&
      document.querySelector('[data-save-status="saved"]');
  }, rowBox.height + resizeBy);
  const resizedMinimum = await row.evaluate(el => el.style.height);
  await stop();
  await start();
  await page.reload();
  await table.waitFor();
  check(await row.evaluate(el => el.style.height) === resizedMinimum, 'row minimum height survives save and backend restart');
  await cells.first().hover();await cells.first().locator('[data-table-cell-select]').click();const fill=page.locator('[data-grid-fill]'),fillBox=await fill.boundingBox(),destination=await cells.nth(4).boundingBox();
  await page.mouse.move(fillBox.x+fillBox.width/2,fillBox.y+fillBox.height/2);await page.mouse.down();await page.mouse.move(destination.x+destination.width*.75,destination.y+destination.height*.75,{steps:5});await page.mouse.up();
  await page.waitForFunction(()=>document.querySelectorAll('[data-table-cell]')[4]?.textContent.includes('Persisted header')&&document.querySelector('[data-save-status="saved"]'));
  await stop();await start();await page.reload();await table.waitFor();check((await cells.nth(4).textContent()).includes('Persisted header')&&(await cells.nth(4).textContent()).includes('中文 😀'),'filled rich cell contents survive backend restart and reload');
  await page.keyboard.press('Escape');await cells.last().locator('p').last().click();await page.keyboard.press('End');await page.keyboard.press('Enter');await page.keyboard.insertText('/table');await page.locator('[data-command-id=table]').click();
  await page.waitForFunction(()=>document.querySelectorAll('[data-table-content]').length===2);
  await page.keyboard.insertText('Nested persisted content');await page.waitForFunction(()=>document.querySelector('[data-save-status="saved"]'));
  await stop();await start();await page.reload();
  await page.waitForFunction(()=>document.querySelectorAll('[data-table-content]').length===2);
  check(await page.locator('[data-table-content] [data-table-content]').count()===1,'nested table structure survives server restart and reload');
  check(await page.locator('[data-table-content] [data-table-content]').textContent()==='Nested persisted content','nested cell contents survive durable restoration');
  check(errors.length===0,'no browser exceptions: '+errors.join('; '));console.log('Table persistence passed ('+assertions+' assertions).');
} finally {await context.close();await browser.close();await api.dispose();await unprotected.dispose();await stop();}
