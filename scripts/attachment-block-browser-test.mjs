import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { createServer } from 'node:net';
import { mkdir, mkdtemp, copyFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { chromium, webkit } from 'playwright';
import { stopChildServer, closeBrowser } from './browser-test-cleanup.mjs';
import { writeEditorCss } from './editor-css.mjs';
import { shellAssets } from './shell-assets.mjs';
import { syntaxAssets } from './syntax-assets.mjs';
import { testPng } from './image-test-fixtures.mjs';
import { wordFixture, excelFixture, powerpointFixture, previewText, wordPageTwoText, wordFlowEndText } from './office-attachment-fixtures.mjs';

const root = resolve(import.meta.dirname, '..');
await mkdir(join(root, '.preview'), { recursive: true });
const directory = await mkdtemp(join(root, '.preview/attachment-block-'));
const assets = join(directory, 'public');
await mkdir(assets);
await syntaxAssets(assets);
await writeEditorCss(root, assets);
for (const name of ['index.html', 'styles.css', 'favicon.svg', 'offline-worker.js']) {
  await copyFile(join(root, 'frontend/public', name), join(assets, name));
}
await copyFile(join(root, '_build/js/release/build/ourdocs/frontend/main/main.js'), join(assets, 'app.js'));
await shellAssets(assets);

const socket = createServer();
await new Promise(resolve => socket.listen(0, '127.0.0.1', resolve));
const port = socket.address().port;
await new Promise(resolve => socket.close(resolve));
const origin = `http://127.0.0.1:${port}`;
const env = { ...process.env, OURDOCS_DB: join(directory, 'data.sqlite'), OURDOCS_ASSETS: assets, OURDOCS_PORT: String(port), OURDOCS_ORIGIN: origin };
for (const [variable, tool] of [['OURDOCS_FFMPEG', 'ffmpeg'], ['OURDOCS_FFPROBE', 'ffprobe']]) {
  if (!env[variable]) env[variable] = spawnSync('which', [tool], { encoding: 'utf8' }).stdout.trim();
}
const seeded = spawnSync(join(root, '_build/native/release/build/ourdocs/backend/seed/seed.exe'), [], { env, encoding: 'utf8' });
assert.equal(seeded.status, 0, seeded.stderr);
const server = spawn(join(root, '_build/native/release/build/ourdocs/backend/server/server.exe'), [], { env });
let log = '';
for (const stream of [server.stdout, server.stderr]) stream.on('data', data => { log += data; });
const errors = [];
const surface = page => page.locator('.blocks-surface');
const connected = page => page.locator('[data-connection-status="connected"]').waitFor({ state: 'attached' });

function pdfFixture() {
  const stream = (text, color) => {
    const contents = `${color} rg 28 32 80 36 re f\n0 g BT /F1 24 Tf 28 312 Td (${text}) Tj ET\n`;
    return `<< /Length ${contents.length} >>\nstream\n${contents}endstream`;
  };
  const page = contents => `<< /Type /Page /Parent 2 0 R /MediaBox [0 0 280 360] /Resources << /Font << /F1 7 0 R >> >> /Contents ${contents} 0 R >>`;
  const objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Count 2 /Kids [3 0 R 4 0 R] >>',
    page(5), page(6), stream('First PDF page', '0.2 0.5 0.8'), stream('Second PDF page', '0.8 0.3 0.2'),
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  let pdf = '%PDF-1.7\n';
  const offsets = objects.map((object, i) => {
    const offset = pdf.length;
    pdf += `${i + 1} 0 obj\n${object}\nendobj\n`;
    return offset;
  });
  const start = pdf.length;
  pdf += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
  for (const offset of offsets) pdf += `${String(offset).padStart(10, '0')} 00000 n \n`;
  return Buffer.from(pdf + `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${start}\n%%EOF\n`);
}

const slideTitles = [previewText, ...Array.from({ length: 7 }, (_, index) => `Slide ${index + 2}`)];
const recoveredFile = Buffer.from('Upload completed before the response was lost');
const files = [
  ['Brief.docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', wordFixture()],
  ['Flow.docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', wordFixture({ flow: true })],
  ['Picture.png', 'image/png', testPng()],
  ['Budget.xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', excelFixture()],
  ['Talk.pptx', 'application/vnd.openxmlformats-officedocument.presentationml.presentation', powerpointFixture(slideTitles)],
  ['Reference.PDF', 'application/pdf', pdfFixture()],
  ['Broken.pdf', 'application/pdf', Buffer.from('This file is not a PDF')],
  ['Recovered.txt', 'text/plain', recoveredFile],
  ['Notes.txt', 'text/plain', Buffer.from('Attachment contents')],
];
let browser;
async function open(username, viewport, route = '/documents/welcome') {
  const page = await browser.newPage({ viewport, acceptDownloads: true });
  page.on('pageerror', error => errors.push(error.stack));
  await page.goto(origin + route);
  await page.getByLabel('Username or email').fill(username);
  await page.getByLabel('Password', { exact: true }).fill('Ourdocs123!');
  await page.getByRole('button', { name: 'Sign in', exact: true }).click();
  await surface(page).waitFor();
  if (username === 'alice') await connected(page);
  return page;
}

async function drop(page, items, editing) {
  const target = surface(page).locator('[data-block-id]').first();
  await target.scrollIntoViewIfNeeded();
  await target.evaluate((el, { items, editing }) => {
    const dataTransfer = new DataTransfer();
    for (const [name, type, bytes] of items) {
      dataTransfer.items.add(new File([Uint8Array.from(bytes)], name, { type }));
    }
    const rect = el.getBoundingClientRect();
    const event = (type, x = rect.left + 10, y = rect.top + 2) => new DragEvent(type, { dataTransfer, bubbles: true, cancelable: true, clientX: x, clientY: y });
    const root = el.closest('.blocks-surface');
    const indicator = () => root.querySelector('.editor-drop-indicator');
    if (el.dispatchEvent(event('dragover'))) throw new Error('File navigation was not prevented');
    if (!!indicator() !== editing) throw new Error('Wrong drop indicator state');
    if (editing) {
      if (indicator().nextElementSibling !== el || indicator().dataset.dropTarget !== el.dataset.blockId ||
          getComputedStyle(indicator(), '::after').borderStyle !== 'dashed') throw new Error('Wrong drop placeholder');
      root.dispatchEvent(event('dragleave'));
      if (indicator()) throw new Error('Drop indicator remained after leaving the editor');
      el.dispatchEvent(event('dragover'));
      const { x, y, width, height } = indicator().getBoundingClientRect();
      root.dispatchEvent(event('dragover', x + width / 2, y + height / 2));
      if (indicator()?.nextElementSibling !== el) throw new Error('Target changed inside the drop placeholder');
      root.dispatchEvent(event('drop', x + width / 2, y + height / 2));
    } else el.dispatchEvent(event('drop'));
    if (indicator()) throw new Error('Drop indicator remained after drop');
  }, { items: items.map(([name, type, data]) => [name, type, [...data]]), editing });
}

async function dropAfterScrolling(page) {
  const editor = surface(page);
  const destination = await editor.evaluate(async root => {
    const attachments = root.querySelectorAll('[data-block-atomic="attachment"]');
    const first = attachments[0], lower = attachments[3];
    const scrollport = root.closest('[data-editor-scrollport]');
    scrollport.style.overflowAnchor = 'none';
    root.style.minHeight = '1500px';
    const initial = first.getBoundingClientRect();
    const x = Math.round(initial.left + 32), y = Math.round(initial.top + 4);
    const outside = document.elementFromPoint(initial.left - 12, y);
    const dataTransfer = new DataTransfer();
    dataTransfer.items.add(new File(['Scrolled attachment'], 'Scrolled.txt', { type: 'text/plain' }));
    const fire = (node, type, clientX = x) => node.dispatchEvent(new DragEvent(type, {
      dataTransfer, clientX, clientY: y, bubbles: true, cancelable: true,
    }));
    const indicator = () => root.querySelector('.editor-drop-indicator');
    fire(first, 'dragover');
    if (indicator()?.nextElementSibling !== first) throw new Error('Expected the first attachment as the initial target');
    fire(outside, 'dragover', x - 44);
    if (indicator()) throw new Error('The old drop indicator survived a move into the gutter');

    // Use the lower block's middle so either side of that block is a valid
    // result. The assertion below ties the committed side to the visible slot.
    const lowerBounds = lower.getBoundingClientRect();
    fire(first, 'dragover');
    const previousScroll = scrollport.scrollTop;
    scrollport.scrollTop += lowerBounds.top + lowerBounds.height / 2 - y;
    if (scrollport.scrollTop === previousScroll) throw new Error('The fixture needs a scrollable document');
    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    const slot = indicator();
    if (slot?.dataset.dropTarget !== lower.dataset.blockId) {
      const hit = document.elementFromPoint(x, y)?.closest('[data-block-id]')?.dataset.blockId;
      throw new Error('Wrong target after scrolling: ' + JSON.stringify({
        hit, expected: lower.dataset.blockId, actual: slot?.dataset.dropTarget,
        scrolledBy: scrollport.scrollTop - previousScroll, y, lowerTop: lower.getBoundingClientRect().top,
      }));
    }
    const after = slot.dataset.dropAfter === 'true';
    const slotRect = slot.getBoundingClientRect();
    const dropY = Math.round(slotRect.top + slotRect.height / 2);
    const dropX = Math.round(slotRect.left + slotRect.width / 2);
    const receiver = document.elementFromPoint(dropX, dropY);
    if (!receiver) throw new Error('Drop slot is outside the viewport: ' + JSON.stringify({
      slot: slotRect.toJSON(), lower: lower.getBoundingClientRect().toJSON(),
      prev: slot.previousElementSibling?.dataset.blockId, next: slot.nextElementSibling?.dataset.blockId,
      after, scrollTop: scrollport.scrollTop,
    }));
    receiver.dispatchEvent(new DragEvent('drop', {
      dataTransfer, clientX: dropX, clientY: dropY, bubbles: true, cancelable: true,
    }));
    if (indicator()) throw new Error('Drop indicator remained after inserting at the scrolled destination');
    return { id: lower.dataset.blockId, after };
  });
  const inserted = editor.locator('[data-block-atomic="attachment"]').filter({ hasText: 'Scrolled.txt' });
  await inserted.waitFor();
  assert.equal(await inserted.evaluate((element, after) =>
    (after ? element.previousElementSibling : element.nextElementSibling)?.dataset.blockId, destination.after), destination.id);
}

try {
  for (let attempt = 0; ; attempt++) {
    if (await fetch(origin + '/api/health').then(response => response.ok, () => false)) break;
    if (server.exitCode !== null || attempt === 99) throw new Error(log);
    await new Promise(resolve => setTimeout(resolve, 40));
  }
  browser = await (process.env.OURDOCS_BROWSER === 'webkit' ? webkit : chromium).launch({ headless: true });
  const writer = await open('alice', { width: 1280, height: 900 });
  const loseUploadResponse = async route => {
    const request = route.request();
    if (request.method() !== 'PUT' || !request.postDataBuffer()?.equals(recoveredFile)) {
      await route.continue();
      return;
    }
    const response = await route.fetch();
    assert.equal(response.status(), 200, await response.text());
    await route.abort();
  };
  await writer.route('**/attachments/*/content', loseUploadResponse);
  await drop(writer, files, true);
  await surface(writer).locator('.attachment-card').last().waitFor();
  await surface(writer).locator('.blocks-image[data-image-status="ready"]').waitFor();
  await writer.unroute('**/attachments/*/content', loseUploadResponse);
  assert.deepEqual(await surface(writer).locator('[data-block-atomic="attachment"], [data-block-atomic="image"]').evaluateAll(blocks =>
    blocks.map(block => block.querySelector('.attachment-filename')?.textContent ?? block.querySelector('img')?.alt)), files.map(file => file[0]));
  await writer.locator('[data-save-status="saved"]').waitFor({ state: 'attached' });
  const wordBlock = surface(writer).locator('[data-block-atomic="attachment"]').filter({ hasText: 'Brief.docx' });
  const wordBlockId = await wordBlock.getAttribute('data-block-id');
  await wordBlock.hover();
  await writer.locator(`[data-block-rail="${wordBlockId}"] [data-block-type="attachment"]`).click();
  const blockMenu = writer.locator('[data-command-menu]');
  await blockMenu.locator('.ui-menu-heading').getByText('Attachment', { exact: true }).waitFor();
  await writer.keyboard.press('Escape');
  await blockMenu.waitFor({ state: 'hidden' });

  const share = await writer.request.post(origin + '/api/documents/welcome/shares', {
    headers: { 'X-Ourdocs-Request': '1' }, data: { role: 'viewer' },
  });
  assert.equal(share.status(), 201);
  const reader = await open('bob', { width: 420, height: 820 }, '/shared/' + (await share.json()).token);
  await reader.locator('.blocks-surface[aria-readonly="true"]').waitFor();
  if (process.env.OURDOCS_CAPTURE_ATTACHMENTS) await reader.screenshot({ path: join(directory, 'office-cards.png') });
  const cardCount = files.filter(([, type]) => type !== 'image/png').length;
  assert.equal(await surface(reader).locator('.attachment-card').count(), cardCount);
  await drop(reader, [['Reader.txt', 'text/plain', Buffer.from('Ignored')]], false);
  assert.equal(await surface(reader).locator('.attachment-card').count(), cardCount);
  for (const name of ['Brief.docx', 'Flow.docx', 'Budget.xlsx', 'Talk.pptx']) {
    const opener = reader.getByRole('button', { name: name });
    await opener.click();
    const viewer = reader.locator('.attachment-viewer[open]');
    await viewer.locator('[data-office-ready="true"]').waitFor();
    const frame = viewer.frameLocator('iframe[title="' + name + '"]');
    if (name.endsWith('.docx')) {
      const pages = frame.locator('.word-page');
      if (name === 'Brief.docx') {
        assert.equal(await pages.count(), 2);
        assert.equal(await pages.first().locator('svg text').first().textContent(), `${previewText} <img src=x>`);
        assert.equal(await pages.last().locator('svg text').first().textContent(), wordPageTwoText);
        assert.equal(await frame.locator('img').count(), 0);
        assert.ok(await pages.first().locator('svg text').first().evaluate(async text => {
          const family = text.getAttribute('font-family');
          const faces = await document.fonts.load(`16px "${family}"`, text.textContent);
          return faces.some(face => face.status === 'loaded' && face.family.replaceAll('"', '') === family);
        }));
      } else {
        assert.ok(await pages.count() > 1);
        assert.match(await pages.last().textContent(), new RegExp(wordFlowEndText));
      }
    } else if (name.endsWith('.xlsx')) {
      await frame.locator('td').getByText(previewText, { exact: true }).waitFor();
      await frame.locator('td').getByText('42', { exact: true }).waitFor();
      await frame.locator('[data-excel-sheet-tab="Forecast"]').click();
      await frame.locator('td').getByText('Second worksheet', { exact: true }).waitFor();
    } else {
      const documentSurface = frame.locator('#office-document');
      const slides = frame.locator('.pptx-slide');
      const thumbnail = page => frame.locator(`#office-slides button[data-page="${page}"]`);
      const active = page => frame.locator(`#office-slides button[data-page="${page}"][aria-current="page"]`);
      const slidePosition = slide => slide.evaluate(element => {
        const surface = element.closest('#office-document');
        const viewport = surface.getBoundingClientRect();
        const bounds = element.getBoundingClientRect();
        return {
          scrollTop: surface.scrollTop,
          inViewport: bounds.top >= viewport.top && bounds.bottom <= viewport.bottom,
        };
      });
      assert.equal(await slides.count(), slideTitles.length);
      assert.ok((await slides.first().locator('svg').getAttribute('viewBox')).endsWith('720 540'));
      await slides.first().locator('text').filter({ hasText: previewText }).waitFor();
      const last = slideTitles.length;
      await active(1).waitFor();
      const initial = await slidePosition(slides.last());
      await thumbnail(last).click();
      const navigated = await slidePosition(slides.last());
      assert.ok(navigated.scrollTop > initial.scrollTop, 'Clicking a slide thumbnail must scroll the presentation');
      assert.equal(initial.inViewport, false);
      assert.equal(navigated.inViewport, true);
      await active(last).waitFor();
      await documentSurface.evaluate(element => { element.scrollTop = 0; });
      await active(1).waitFor();
      await thumbnail(1).press('End');
      await active(last).waitFor();
      assert.equal((await slidePosition(slides.last())).inViewport, true);
    }
    if (process.env.OURDOCS_CAPTURE_ATTACHMENTS) {
      await reader.screenshot({ path: join(directory, name + '.png') });
    }
    await reader.keyboard.press('Escape');
    await viewer.waitFor({ state: 'hidden' });
    assert.ok(await opener.evaluate(el => document.activeElement === el));
  }

  const sidebar = writer.locator('#workspace-sidebar');
  const sidebarAppearance = () => sidebar.evaluate(element => {
    const style = getComputedStyle(element);
    return [element.getBoundingClientRect().width, style.borderRadius, style.boxShadow];
  });
  const beforePdf = await sidebarAppearance();
  await writer.getByRole('button', { name: /Reference\.PDF/ }).click();
  await writer.locator('.attachment-pdf-page').getByText('1 of 2', { exact: true }).waitFor();
  await writer.keyboard.press('Escape');
  await writer.locator('.attachment-viewer').waitFor({ state: 'hidden' });
  assert.deepEqual(await sidebarAppearance(), beforePdf);
  const resize = writer.locator('[data-sidebar-resize]');
  const edge = await resize.boundingBox();
  const x = edge.x + edge.width / 2, y = edge.y + edge.height / 2;
  await writer.mouse.move(x, y);
  await writer.mouse.down();
  await writer.mouse.move(x - 40, y, { steps: 4 });
  await writer.mouse.up();
  assert.equal((await sidebarAppearance())[0], beforePdf[0] - 40);

  const pdfOpener = reader.getByRole('button', { name: /Reference\.PDF/ });
  const viewer = reader.locator('.attachment-viewer[open]');
  const pdfPages = viewer.locator('.pdfViewer .page');
  const pdfPage = page => pdfPages.nth(page - 1);
  const pageCounter = viewer.locator('.attachment-pdf-page');
  await pdfOpener.click();
  await pageCounter.getByText('1 of 2', { exact: true }).waitFor();
  assert.equal(await pdfPages.count(), 2);
  await pdfPage(1).locator('.textLayer').getByText('First PDF page', { exact: true }).waitFor();
  const painted = canvas => {
    const pixels = canvas.getContext('2d').getImageData(0, 0, canvas.width, canvas.height).data;
    for (let i = 0; i < pixels.length; i += 4) {
      if (pixels[i + 3] && Math.max(pixels[i], pixels[i + 1], pixels[i + 2]) - Math.min(pixels[i], pixels[i + 1], pixels[i + 2]) > 40) return true;
    }
    return false;
  };
  assert.ok(await pdfPage(1).locator('canvas').evaluate(painted));
  assert.equal(await viewer.getByRole('button', { name: 'Previous page' }).isDisabled(), true);
  await viewer.getByRole('button', { name: 'Next page' }).click();
  await pageCounter.getByText('2 of 2', { exact: true }).waitFor();
  await pdfPage(2).locator('.textLayer').getByText('Second PDF page', { exact: true }).waitFor();
  assert.ok(await pdfPage(2).locator('canvas').evaluate(painted));
  const fitted = (await pdfPage(2).boundingBox()).width;
  await viewer.getByRole('button', { name: 'Zoom in' }).click();
  assert.ok((await pdfPage(2).boundingBox()).width > fitted);
  await viewer.getByRole('button', { name: 'Fit to width' }).click();
  assert.ok(Math.abs((await pdfPage(2).boundingBox()).width - fitted) < 1);
  if (process.env.OURDOCS_CAPTURE_ATTACHMENTS) await reader.screenshot({ path: join(directory, 'pdf-viewer.png') });
  const pdfDownload = reader.waitForEvent('download');
  await viewer.getByRole('button', { name: 'Download original' }).click();
  assert.equal((await pdfDownload).suggestedFilename(), 'Reference.PDF');
  await reader.keyboard.press('Escape');
  await viewer.waitFor({ state: 'hidden' });
  assert.ok(await pdfOpener.evaluate(el => document.activeElement === el));
  await reader.getByRole('button', { name: /Broken\.pdf/ }).click();
  await viewer.getByText('Could not preview this file. Download the original to open it.').waitFor();
  await viewer.getByRole('button', { name: 'Close file viewer' }).click();
  await viewer.waitFor({ state: 'hidden' });
  await pdfOpener.click();
  await pageCounter.getByText('1 of 2', { exact: true }).waitFor();
  await reader.keyboard.press('Escape');
  await viewer.waitFor({ state: 'hidden' });

  const notes = reader.locator('.attachment-card').filter({ hasText: 'Notes.txt' });
  const download = reader.waitForEvent('download');
  await notes.getByRole('button', { name: 'Download original' }).click();
  assert.equal((await download).suggestedFilename(), 'Notes.txt');
  await writer.locator('.attachment-card').filter({ hasText: 'Notes.txt' }).locator('.attachment-info').click();
  await writer.keyboard.press('Backspace');
  await writer.locator('.attachment-card').filter({ hasText: 'Notes.txt' }).waitFor({ state: 'detached' });
  await writer.keyboard.press('ControlOrMeta+z');
  await writer.locator('.attachment-card').filter({ hasText: 'Notes.txt' }).waitFor();
  await writer.locator('[data-save-status="saved"]').waitFor({ state: 'attached' });

  const dragPage = await open('alice', { width: 1280, height: 650 });
  await dropAfterScrolling(dragPage);
  assert.deepEqual(errors, []);
  console.log(`Attachment browser regression passed (${directory})`);
} catch (error) {
  console.error(log);
  throw error;
} finally {
  try { if (browser) await closeBrowser(browser); }
  finally { await stopChildServer(server); }
}
